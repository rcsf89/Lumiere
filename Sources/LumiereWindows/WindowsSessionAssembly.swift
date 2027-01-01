import CWinNative
import Dispatch
import Foundation
import WinSDK
import LumiereCore
import LumierePlatform
import LumiereProviders
import LumiereRuntime

/// Reads through `primary` first and falls back to `secondary` when the
/// primary has no value. Writes always go to `primary`; removes hit both so
/// a stale fallback copy cannot resurrect a deleted secret.
public struct ChainedSecretStore: SecretStore {
    private let primary: any SecretStore
    private let fallback: any SecretStore

    public init(primary: any SecretStore, fallback: any SecretStore) {
        self.primary = primary
        self.fallback = fallback
    }

    public func secret(for ref: SecretRef) async throws -> Secret? {
        if let secret = try await primary.secret(for: ref) {
            return secret
        }
        return try await fallback.secret(for: ref)
    }

    public func setSecret(_ secret: Secret, for ref: SecretRef) async throws {
        try await primary.setSecret(secret, for: ref)
    }

    public func removeSecret(for ref: SecretRef) async throws {
        try await primary.removeSecret(for: ref)
        // EnvironmentSecretStore is read-only and throws `.unsupported`;
        // a missing env entry is already the desired end state there.
        try? await fallback.removeSecret(for: ref)
    }
}

/// Stand-in `SpeechToTextProvider` used when no transcription provider is
/// configured: the pipeline builds and text turns work, while `startListening`
/// fails with a clear `.unsupported` error instead of trapping.
public struct UnavailableSpeechToTextProvider: SpeechToTextProvider {
    public let id = ProviderID(rawValue: "windows-unavailable-stt")
    public let kind: ProviderKind = .speechToText
    public let displayName = "Reconhecimento de voz indisponível"
    public let capabilities: Set<Capability> = [.speechToText]

    public init() {}

    public func supportedLocales() async -> [String] { [] }

    public func makeSession(locale: String, format: AudioFormat) async throws -> any SpeechToTextSession {
        throw LumiereError.unsupported("Não está configurado nenhum serviço de reconhecimento de voz. Podes continuar por escrito.")
    }
}

/// Event-driven wait for an application the turn opened to come to the front.
/// Polls the Win32 foreground window; no fixed sleeps beyond the 50 ms tick.
public struct WindowsFrontApplicationWaiter: FrontApplicationWaiting {
    public init() {}

    public func waitUntilFront(_ app: AppRef, timeout: Duration) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while true {
            if Task.isCancelled { return false }
            if let front = foregroundWindow(), app.pid > 0, front.pid == app.pid,
               let expected = app.bundleID, front.appRef.bundleID == expected,
               isExactForegroundWindow(.init(pid: front.pid, token: handleValue(front.handle), frame: front.frame)) { return true }
            if clock.now >= deadline { return false }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }
}

/// One stderr line per diagnostic (planner calls, blocked steps, interrupts).
/// Ids, times and tags only — never the person's words nor the screen.
enum WindowsTrace {
    static func log(_ line: String) {
        StderrLogSink().log(.debug, category: "lumiere", line)
    }
}

/// Sharing a service key with a decision model is not permission to send that
/// model a screenshot, audio or video. Only the selected text model has a
/// separate opt-in for images in the Windows UI. Enforce at the decision port.
private struct WindowsTextOnlyDecision: DecisionProvider {
    let base: any DecisionProvider
    var id: ProviderID { base.id }
    var kind: ProviderKind { base.kind }
    var displayName: String { base.displayName }
    var capabilities: Set<Capability> {
        base.capabilities.intersection([.textInput, .decisionChoice, .decisionNoul, .decisionScore])
    }
    var limits: DecisionLimits { base.limits }
    var answerTimeout: Duration? { base.answerTimeout }
    func warmUp() async { await base.warmUp() }
    func decide(_ request: DecisionRequest) async throws -> DecisionResponse {
        for evidence in request.evidence {
            switch evidence.value {
            case .text, .json: break
            case .image, .audio, .video: throw LumiereError.unsupported("decision.textOnly")
            }
        }
        for question in request.questions.values {
            if case .box = question.kind { throw LumiereError.unsupported("decision.textOnly") }
        }
        return try await base.decide(request)
    }
}

/// The `TurnRouter` port over `TurnRouterEngine`, mirroring the macOS
/// `InvokedRouter`: the outbound snapshot is pruned of our own UI and stripped
/// of secure/hidden values before it can reach a provider, and a FastPath
/// "set aside" still produces the spoken explanation instead of silence.
struct WindowsInvokedRouter: TurnRouter, DirectTextWriting, EarlyRoundPlanning, ScreenlessRouting {
    let engine: TurnRouterEngine
    let agent: AgentProcessIdentity
    let boundary: WindowsSessionBoundary

    /// Keep the original observation available to the safety gate. Only the
    /// outbound tree is pruned, including descendants whose owner was not
    /// populated.
    func externalSnapshot(_ source: AccessibilitySnapshot?,
                          metadata: ObservationMetadata? = nil) -> AccessibilitySnapshot? {
        let identity = agent
        guard boundary.isActive, var snapshot = source, !identity.matches(snapshot.app) else { return nil }
        var removed = Set(snapshot.elements.filter { identity.matches($0.app) }.map(\.id))
        if !removed.isEmpty {
            var children: [ElementID: [ElementID]] = [:]
            for element in snapshot.elements {
                if let parent = element.parent { children[parent, default: []].append(element.id) }
            }
            var pending = Array(removed)
            while let parent = pending.popLast() {
                for child in children[parent, default: []] where removed.insert(child).inserted {
                    pending.append(child)
                }
            }
            snapshot.elements.removeAll { removed.contains($0.id) }
            if let focus = snapshot.focusedElement, removed.contains(focus) { snapshot.focusedElement = nil }
        }
        var secureIDs: Set<ElementID> = []
        if let metadata {
            secureIDs.formUnion(metadata.secureElementIDs)
            secureIDs.formUnion(metadata.hiddenValueElementIDs)
            if metadata.focusedElementIsSecure,
               let focusedID = metadata.focusedElement?.id ?? snapshot.focusedElement {
                secureIDs.insert(focusedID)
            }
        }
        for index in snapshot.elements.indices {
            let element = snapshot.elements[index]
            if secureIDs.contains(element.id) || SurfaceClassifier.isSecureTextField(element) {
                snapshot.elements[index].value = nil
                snapshot.elements[index].placeholder = nil
                snapshot.elements[index].help = nil
            }
        }
        return snapshot
    }

    func warmUp() async {
        guard boundary.isActive, !Task.isCancelled else { return }
        async let grammar: Void? = engine.jevOnly?.prewarm()
        async let decision: Void? = engine.decisionProvider?.warmUp()
        async let writing: Void? = engine.generator?.warmUp()
        _ = await (grammar, decision, writing)
    }

    func screenNeed(_ transcript: Transcript, context: RoutingContext) -> ScreenNeed {
        transcript.isFinal ? engine.screenNeed(transcript, context: context) : .wholeScreen
    }

    func settles(_ transcript: Transcript, on snapshot: AccessibilitySnapshot, context: RoutingContext) -> Bool {
        engine.settles(transcript, on: snapshot, context: context)
    }

    func needsNoModel(_ transcript: Transcript, on snapshot: AccessibilitySnapshot, context: RoutingContext) -> Bool {
        engine.needsNoModel(transcript, on: snapshot, context: context)
    }

    /// Direct writing uses the planner's own split and text model, fallback and limits included.
    private var writer: DirectTextWriter {
        DirectTextWriter(fastPath: engine.fastPath, generator: engine.generator,
                         limits: engine.textModelWait, onCall: engine.onPlannerCall)
    }

    func directWritingInstruction(for transcript: Transcript, snapshot: AccessibilitySnapshot?) -> String? {
        guard boundary.isActive, !Task.isCancelled else { return nil }
        return writer.directWritingInstruction(for: transcript, snapshot: nil)
    }

    func directWritingPlan(for transcript: Transcript, snapshot: AccessibilitySnapshot?) -> DirectWritePlan? {
        guard boundary.isActive, !Task.isCancelled else { return nil }
        return writer.directWritingPlan(for: transcript, snapshot: nil)
    }

    func directTextStream(instruction: String, locale: String) -> AsyncThrowingStream<String, Error>? {
        guard boundary.isActive, !Task.isCancelled else { return nil }
        return writer.directTextStream(instruction: instruction, locale: locale)
    }

    func directTextStream(instruction: String, locale: String, hasTitle: Bool) -> AsyncThrowingStream<String, Error>? {
        guard boundary.isActive, !Task.isCancelled else { return nil }
        return writer.directTextStream(instruction: instruction, locale: locale, hasTitle: hasTitle)
    }

    func cancelSpeculation() async {
        await engine.cancelSpeculation()
    }

    func earlyRound(transcript: Transcript, context: RoutingContext) async -> EarlyPlannerRound? {
        guard boundary.isActive, !Task.isCancelled else { return nil }
        var outbound = context
        outbound.snapshot = externalSnapshot(context.snapshot, metadata: context.observationMetadata)
        return await engine.earlyRound(transcript: transcript, context: outbound)
    }

    func speculate(transcript: Transcript, context: RoutingContext) async -> PreparedRoute? {
        guard boundary.isActive, !Task.isCancelled else { return nil }
        var outbound = context
        outbound.snapshot = externalSnapshot(context.snapshot, metadata: context.observationMetadata)
        return await engine.speculate(transcript: transcript, context: outbound)
    }

    func route(transcript: Transcript, context: RoutingContext) async throws -> TurnRoute {
        try await route(transcript: transcript, context: context, preparedRoute: nil)
    }

    func route(transcript: Transcript, context: RoutingContext, preparedRoute: PreparedRoute?) async throws -> TurnRoute {
        try boundary.checkActive()
        guard transcript.isFinal else { return .ignore }
        let snapshot = externalSnapshot(context.snapshot, metadata: context.observationMetadata)
        switch try await engine.route(transcript: transcript, snapshot: snapshot,
            screenImage: context.screenImage, context: RouterSessionContext(context),
            speculated: preparedRoute) {
        // A menu item already did it: there is nothing to run and nothing to explain.
        case let .steps(steps, _, .local) where steps.isEmpty
            && engine.fastPath.evaluate(transcript: transcript, sessionOpen: context.sessionOpen, snapshot: snapshot,
                                        lastActionLine: context.history.last?.redactedLine).intent != nil:
            return .local(steps: [], spokenReply: nil)
        case let .steps(steps, _, .local) where steps.isEmpty:
            return .local(steps: [], spokenReply: setAsideReply(transcript, context: context, snapshot: snapshot))
        case let .steps(steps, _, .local):
            let searched = steps.count == 1 && steps[0].rationale == SearchSites.browserSearchRationale
            return .local(steps: steps, spokenReply: searched ? SpokenMessages.searchedInBrowser() : nil)
        case let .steps(steps, _, .decision): return .decision(steps: steps)
        case let .planned(stream, _): return .planner(stream: stream)
        case let .menuNotice(notice, _): return .menuNotice(notice)
        case let .unableToDecide(message, _): return .local(steps: [], spokenReply: message)
        // The person invoked the assistant on purpose: a request set aside is
        // answered, never met with silence.
        case .ignored: return .local(steps: [], spokenReply: setAsideReply(transcript, context: context, snapshot: snapshot))
        case let .continuous(request, _): return .continuous(request)
        case .steps: return .ignore
        }
    }

    /// Why the FastPath set the request aside, in the person's words, and one
    /// log line with the reason tag and the word count (never the words).
    func setAsideReply(_ transcript: Transcript, context: RoutingContext,
                       snapshot: AccessibilitySnapshot?) -> String? {
        let fast = engine.fastPath.evaluate(transcript: transcript, sessionOpen: context.sessionOpen,
                                            snapshot: snapshot, lastActionLine: context.history.last?.redactedLine)
        let words = TextNormalizer.words(TextNormalizer.normalize(transcript.text)).count
        WindowsTrace.log("router: set aside reason=\(fast.reason?.rawValue ?? "none") words=\(words) "
            + "input=\(transcript.providerID == FastPathEngine.typedProviderID ? "typed" : "voice")")
        if fast.stop { return nil }
        switch fast.reason {
        case .incompleteUtterance:
            return SpokenMessages.notARequest(.incomplete)
        case .trivialFragment:
            return SpokenMessages.notARequest(.nothingHeard)
        case .notAddressed where words <= 2:
            return SpokenMessages.notARequest(.nothingHeard)
        default:
            return SpokenMessages.notARequest(.notACommand)
        }
    }

    func continuePlanner(transcript: Transcript, context: RoutingContext) async throws
        -> AsyncThrowingStream<PlannedStep, Error>? {
        try boundary.checkActive()
        var outbound = context
        outbound.snapshot = externalSnapshot(context.snapshot, metadata: context.observationMetadata)
        return try await engine.continuePlanner(transcript: transcript, context: outbound)
    }
}

/// Cached WTS availability for synchronous fences (coordinator probe and
/// input `verifyBoundary`), so neither reads the assembly's `sessionLock`
/// nor can deadlock against it. The assembly mirrors every availability
/// transition and the claimed session boundary here while holding
/// `sessionLock`; this gate never calls back into the assembly, so the
/// lock order is always `sessionLock` -> gate -> boundary. `epoch` bumps
/// on every availability transition, letting an explicit activation tell
/// that a lock (even one already unlocked again) crossed it.
private final class WindowsAssemblySessionGate: @unchecked Sendable {
    private let lock = NSLock()
    private var available = true
    private var epoch: UInt64 = 0
    private var currentBoundary: WindowsSessionBoundary?

    var isAvailable: Bool { lock.withLock { available } }

    var snapshot: (available: Bool, epoch: UInt64) {
        lock.withLock { (available, epoch) }
    }

    func acceptsActivation(epoch expected: UInt64) -> Bool {
        lock.withLock { available && epoch == expected }
    }

    func setAvailable(_ value: Bool) {
        lock.withLock {
            guard available != value else { return }
            available = value
            epoch &+= 1
        }
    }

    func install(_ boundary: WindowsSessionBoundary) {
        lock.withLock { currentBoundary = boundary }
    }

    func clearCurrentBoundary() {
        lock.withLock { currentBoundary = nil }
    }

    /// Fence for the assembly's shared input driver: input is admitted only
    /// while the session is available and a claimed coordinator boundary is
    /// still active. A boundary revoked at lock can never become active
    /// again; per-session drivers bind their exact boundary, so a pre-lock
    /// turn cannot pass after unlock on a successor session. Residual: a
    /// direct caller of this shared driver is not tied to a turn, so it is
    /// admitted whenever the current session is.
    func verifyCurrent() throws {
        let (available, boundary) = lock.withLock { (available, currentBoundary) }
        guard available, boundary?.isActive == true else { throw CancellationError() }
    }
}

/// Wires the full `LumiereRuntime` pipeline on Windows: screen observer,
/// safety gate, executor, voice pipeline, router and session coordinator.
///
/// `SessionCoordinator` is single-use, so `reloadConfiguration()` stops the
/// current one and builds a fresh pipeline from the saved provider
/// configuration; `start()` after `stop()` does the same.
public final class WindowsSessionAssembly: @unchecked Sendable {
    // MARK: - Platform ports (public so the app shell and CLI can reach them)

    public var screen: WindowsScreenSource? { sessionLock.withLock { sessionResources?.screen } }
    public let accessibility: WindowsAccessibilityReader
    public let input: WindowsInputDriver
    public let applications: WindowsApplicationController
    public let textInserter: WindowsTextInserter
    public let microphone: WindowsAudioInput
    public let listening: SharedMicrophone
    public let tail: MicrophoneTail
    public let speakers: WindowsAudioOutput
    private let assistantSpeakers: AssistantSpeakers
    /// The overlay the coordinator drives (native pill or a custom one).
    public let overlay: any Overlay
    /// The native overlay when one is in use: own-point filtering for user
    /// activity and `handleAction` routing for UI callbacks. Nil with a
    /// custom non-native overlay (there are then no own windows to filter).
    public let uiOverlay: WindowsOverlay?
    public let pointerGuide: WindowsPointerGuide
    public let uiHost: WindowsUIHost?
    /// Follow-ups and undo data belong to the same provider/locale lifetime, never a later one.
    public var journal: ActionJournal { sessionLock.withLock { sessionResources?.journal ?? ActionJournal(retainsUndo: false) } }
    public var recentRequest: RecentRequest { sessionLock.withLock { sessionResources?.recentRequest ?? RecentRequest() } }
    public let eventBus = EventBus()
    public let catalog: InstalledAppsCatalog
    public var screenObserver: ScreenObserver? { sessionLock.withLock { sessionResources?.observer } }

    /// `UserDefaults` key mirroring the settings window's silent-mode toggle.
    public static let silentModeDefaultsKey = "Lumiere.silentMode"
    /// `UserDefaults` key for the invocation hotkey (`"modifiers,vk"` decimal).
    public static let hotkeyDefaultsKey = "Lumiere.invocationShortcut"

    private let includeConsoleHostsAsOwn: Bool
    private let secrets: any SecretStore
    private let configurationStore: ConfigurationStore
    // Separate injectable domain for display preferences only, never provider or speech settings.
    private let interfaceDefaults: UserDefaults
    private let headlessLanguageOrder: WindowsInterfaceLanguageOrder
    private let offlinePortugalDecoder: (any OfflinePortugalDecoder)?
    private struct SessionResources {
        let boundary: WindowsSessionBoundary
        let screen: WindowsScreenSource
        let observer: ScreenObserver
        let journal: ActionJournal
        let recentRequest: RecentRequest
        let locale: String
        let vision: Bool
        let providerPolicy: SessionProviderPolicy
        let replyVoice: VoicePipeline
        let listeningMonitor = WindowsSessionMonitorLifetime()
    }
    /// Lowers the sound of the computer while the person speaks, and gives it back.
    private let listeningVolume = ListeningVolume()
    /// Protects the current claim and revocation. Never held across an await.
    private let sessionLock = NSLock()
    private let replySpeechGate: ReplySpeechGate
    private var session: SessionCoordinator?
    private var sessionResources: SessionResources?
    private var building: [Foundation.UUID: WindowsSessionBoundary] = [:]
    private var retiringSessions = 0
    private var settingsTests = WindowsSettingsTestState()
    // Model metadata only. Never cache the access key or a response body.
    private var goCatalog: (requestID: String, models: [ProviderModelInfo])?
    /// Access only with sessionLock held, alongside the session claim.
    private var settingsChanging: Bool { settingsTests.isSaving }
    private var sessionGeneration: UInt64 = 0
    /// WTS session availability (lock/disconnect/logoff fence), guarded by
    /// `sessionLock`. Orthogonal to whether a coordinator currently exists:
    /// becoming available again never builds one by itself.
    private var sessionAvailable = true
    /// Synchronous mirror of `sessionAvailable` plus the claimed boundary,
    /// for the coordinator probe and the input fences (see gate docs).
    private let sessionGate: WindowsAssemblySessionGate
    /// Latest microphone suspension, chained so each one waits for the
    /// previous: `SharedMicrophone` is an actor, so its latch cannot be set
    /// synchronously on the native lock callback. Guarded by `sessionLock`;
    /// an explicit activation awaits it before resuming, so a delayed
    /// suspension can never land after (and undo) that resume. The device
    /// latch (`suspendAndStop`), boundary revoke and tail forget are still
    /// synchronous in `sessionBecameUnavailable()`.
    private var microphoneSuspension: Task<Void, Never>?

    /// - Parameters:
    ///   - uiHost: native shell; when nil the overlay is effectively headless.
    ///   - includeConsoleHostsAsOwn: `true` for console-hosted runs (CLI) so
    ///     the terminal window counts as our own UI; `false` for the desktop
    ///     app so a user's terminal is never treated as Lumiere.
    ///   - overlay: the session-facing overlay; a `WindowsOverlay` also
    ///     becomes `uiOverlay` (own-point filtering). Default builds one
    ///     around `uiHost`.
    ///   - pointerGuide: injectable for tests; default builds it around
    ///     `uiHost`.
    ///   - secrets: isolated Lumière credentials only; never searches inherited environment keys.
    public init(
        uiHost: WindowsUIHost? = nil,
        includeConsoleHostsAsOwn: Bool = true,
        overlay: (any Overlay)? = nil,
        pointerGuide: WindowsPointerGuide? = nil,
        secrets: (any SecretStore)? = nil,
        configurationStore: ConfigurationStore = ConfigurationStore(),
        interfaceDefaults: UserDefaults = .standard,
        // An explicitly supplied activation, including .disabled, wins. The
        // default can discover only an approved recogniser shipped in this build.
        whisperActivation: WindowsWhisperActivation? = nil
    ) {
        self.uiHost = uiHost
        self.includeConsoleHostsAsOwn = includeConsoleHostsAsOwn
        self.configurationStore = configurationStore
        self.interfaceDefaults = interfaceDefaults
        self.headlessLanguageOrder = WindowsInterfaceLanguageOrder(initial: .current(in: interfaceDefaults))
        if let whisperActivation {
            self.offlinePortugalDecoder = whisperActivation.makeDecoder()
        } else {
            // No download, model load or microphone access while building the shell.
            self.offlinePortugalDecoder = WindowsWhisperActivation.bundledDecoderIfAvailable()
        }
        self.replySpeechGate = uiHost?.replySpeechGate ?? ReplySpeechGate(textOnly: UserDefaults.standard.bool(forKey: Self.silentModeDefaultsKey))

        let hostPolicy: WindowsInputHostPolicy = uiHost == nil ? .headless : .requiresHost
        let gate = WindowsAssemblySessionGate()
        sessionGate = gate
        let reader = WindowsAccessibilityReader(includeConsoleHostsAsOwn: includeConsoleHostsAsOwn,
            requireWindowScopedSnapshots: true, inputHostPolicy: hostPolicy,
            mutationAllowed: { (try? gate.verifyCurrent()) != nil })
        accessibility = reader
        // Shared driver fence: no SendInput while the Windows session is
        // unavailable or no claimed coordinator boundary is active. The
        // per-session driver built in `makeSession` binds the exact
        // boundary instead; release cleanup stays unfenced in the driver.
        input = WindowsInputDriver(hostPolicy: hostPolicy,
                                   beforeVolumeKey: { [listeningVolume] in await listeningVolume.giveBackNow() },
                                   verifyBoundary: { try gate.verifyCurrent() })
        applications = WindowsApplicationController(hostPolicy: hostPolicy)
        textInserter = WindowsTextInserter(reader: accessibility)
        microphone = WindowsAudioInput()
        let tail = MicrophoneTail(
            // AudioChunk.hostTimeNanos uses uptime, not the adjustable wall clock.
            now: { DispatchTime.now().uptimeNanoseconds },
            soundPlaying: { await CoreAudioPlaybackProbe().isAnySoundPlaying() }
        )
        self.tail = tail
        listening = SharedMicrophone(microphone, tail: tail, mayOpen: { WindowsMicrophonePreference.available(WindowsMicrophonePreference.storedID()) })
        speakers = WindowsAudioOutput()
        let echoCanceller = WindowsEchoCanceller()
        speakers.setEchoCanceller(echoCanceller)
        microphone.setEchoCanceller(echoCanceller)
        assistantSpeakers = AssistantSpeakers(speakers, tail: tail)
        if let overlay {
            self.overlay = overlay
            self.uiOverlay = overlay as? WindowsOverlay
        } else {
            let native = WindowsOverlay(host: uiHost)
            self.overlay = native
            self.uiOverlay = native
        }
        self.pointerGuide = pointerGuide ?? WindowsPointerGuide(host: uiHost)
        catalog = InstalledAppsCatalog(initialApps: applications.installedApplications(),
                                       aliases: WindowsApplicationController.catalogAliases)
        self.secrets = secrets ?? WindowsCredentialStore()
    }

    // MARK: - Session lifecycle

    /// Call only under sessionLock. Revocation is synchronous; re-admission
    /// merely permits a later explicit press and never opens a microphone.
    private func refreshMicrophoneCheckLocked() {
        uiHost?.publishLocalPttSource()
        uiHost?.setMicrophoneCheckEligible(sessionAvailable && session == nil && building.isEmpty
            && retiringSessions == 0 && !settingsChanging && !settingsTests.hasTest)
    }

    public var isSessionAvailable: Bool { sessionLock.withLock { sessionAvailable } }

    /// Builds a fresh coordinator (providers, router, voice) and starts it.
    /// No-op while a session is alive, and while the Windows session is
    /// unavailable (see `sessionBecameUnavailable()`). This is an explicit
    /// activation: `ensureSession` starts the coordinator with voice
    /// monitoring, which may open the microphone, so the suspension latches
    /// are cleared first (only while available). Reload/settings/unlock
    /// never call this.
    public func start() async {
        guard let epoch = activationEpoch(admission: nil),
              await resumeAfterExplicitActivation(epoch: epoch) else { return }
        await ensureSession(expectedActivationEpoch: epoch)
    }

    /// The order matters: take an assembly snapshot before validating the
    /// shell ticket. If a fence straddles either check, the old shell ticket
    /// fails or the captured assembly epoch is stale. Never acquire the
    /// mirror lock while holding sessionLock. A direct CLI invocation has no
    /// shell ticket but still keeps the epoch sampled at its own entry.
    private func activationEpoch(admission: WindowsExplicitActivationTicket?) -> UInt64? {
        let snapshot = sessionGate.snapshot
        guard snapshot.available, (admission?.isCurrent ?? true),
              sessionGate.acceptsActivation(epoch: snapshot.epoch) else { return nil }
        return snapshot.epoch
    }

    private func nativeInputValidity(_ admission: WindowsExplicitActivationTicket?) -> (@Sendable () -> Bool)? {
        guard let admission else { return nil }
        return { admission.isCurrent }
    }

    /// Clears the microphone suspension latches for one explicit user
    /// activation (`start`, `startListening`, toggle-to-start, text submit),
    /// before any `ensureSession`/`beginListening` that could open the
    /// microphone. Never called from unlock, settings, reload or
    /// foreground paths. Returns false, leaving (or restoring) every latch,
    /// when the session is unavailable or a lock crossed this activation:
    /// the gate epoch is re-checked after the actor hop, so a resume that
    /// raced the fence is re-latched instead of surviving into the next
    /// unlocked session. Clearing a latch opens nothing by itself. Wake
    /// listening has no controller wired into this assembly, so there is
    /// no `allowExplicitArm` to call here.
    private func resumeAfterExplicitActivation(epoch: UInt64) async -> Bool {
        guard sessionGate.acceptsActivation(epoch: epoch), isSessionAvailable else { return false }
        // A suspension still on its way must land before the resume, or it
        // would latch the microphone shut after this activation cleared it.
        if let suspension = sessionLock.withLock({ microphoneSuspension }) {
            await suspension.value
        }
        guard sessionGate.acceptsActivation(epoch: epoch), isSessionAvailable else { return false }
        microphone.allowExplicitStart()
        await listening.resumeAfterExplicitActivation()
        guard sessionGate.acceptsActivation(epoch: epoch), isSessionAvailable else {
            microphone.suspendAndStop()
            await listening.suspend()
            return false
        }
        return true
    }

    /// Revoke this coordinator and all in-flight builds before waiting for shutdown.
    public func stop() async { _ = await retireSession() }

    /// Synchronous WTS fence: the Windows session became unavailable (lock,
    /// disconnect or logoff). Before returning, new work is gated, the current
    /// coordinator and every in-flight build are retired/revoked, pending
    /// confirmations are revoked, the device latch is enqueued and the tail
    /// is forgotten. Only the retired coordinator's shutdown and the
    /// `SharedMicrophone` actor latch finish asynchronously (chained, and
    /// awaited by the next explicit activation); nothing here waits for
    /// them, so the native callback can fence at once. Safe to call
    /// repeatedly and with no session built.
    public func sessionBecameUnavailable() {
        let retired = fenceRetireSession(markingUnavailable: true)
        // Availability transition (not just revocation): pending questions
        // resolve denied, new registrations refuse, epoch bumps.
        uiOverlay?.sessionAvailabilityChanged(false)
        // SharedMicrophone is an actor: chain its suspension so an explicit
        // activation can await it before resuming (see `microphoneSuspension`).
        // Wake listening has no controller wired into this assembly, so
        // there is no `suspendAndDisarm` to call here.
        let listening = self.listening
        sessionLock.withLock {
            let previous = microphoneSuspension
            microphoneSuspension = Task {
                await previous?.value
                await listening.suspend()
            }
        }
        microphone.suspendAndStop()
        tail.forgetAll()
        Task { await self.finishRetiring(retired) }
    }

    /// The Windows session is available again. This only clears the gate and
    /// re-admits new overlay confirmations: it never starts, reloads or
    /// ensures a coordinator, resumes the microphone or re-presents
    /// anything (a revoked confirmation stays revoked). The next explicit
    /// invocation builds afresh.
    public func sessionBecameAvailable() {
        sessionLock.withLock {
            sessionAvailable = true
            sessionGate.setAvailable(true)
            refreshMicrophoneCheckLocked()
        }
        // Re-admit only: no coordinator start/reload/ensure, no microphone
        // or wake resume, nothing re-presented. The next explicit
        // activation clears the latches and builds afresh.
        uiOverlay?.sessionAvailabilityChanged(true)
    }

    /// Ownership of exactly the coordinator/resources one fence retired,
    /// transferred to the asynchronous shutdown half.
    private struct RetiredSession: @unchecked Sendable {
        let coordinator: SessionCoordinator?
        let resources: SessionResources?
        let generation: UInt64
    }

    /// The synchronous half of retiring: revocation claimed under
    /// `sessionLock`, never held across an await. On the unavailable fence
    /// capture gates are suspended (epoch bump) before their boundaries
    /// revoke, so no pre-fence capture ticket can be reused even if a gate
    /// were later resumed.
    private func fenceRetireSession(markingUnavailable: Bool = false) -> RetiredSession {
        let retired = sessionLock.withLock { () -> RetiredSession in
            if markingUnavailable {
                sessionAvailable = false
                // Mirror before revoking below, so synchronous fences close
                // first; gate lock is only ever taken inside `sessionLock`
                // or alone, never the other way round.
                sessionGate.setAvailable(false)
            }
            uiHost?.setMicrophoneCheckEligible(false)
            uiHost?.retireNativeReplyLatency()
            sessionGate.clearCurrentBoundary()
            sessionGeneration &+= 1
            settingsTests.revokeTest()
            if markingUnavailable {
                sessionResources?.boundary.captureGate.suspend()
                for boundary in building.values { boundary.captureGate.suspend() }
            }
            sessionResources?.boundary.revoke()
            for boundary in building.values { boundary.revoke() }
            building.removeAll()
            let retired = RetiredSession(coordinator: session, resources: sessionResources,
                                         generation: sessionGeneration)
            if session != nil { retiringSessions += 1 }
            session = nil
            sessionResources = nil
            return retired
        }
        retired.resources?.listeningMonitor.retire()
        listeningVolume.giveBackBeforeQuitting()
        // Purge this coordinator's context, not a shared object the replacement could be using.
        retired.resources?.recentRequest.forget()
        return retired
    }

    /// The asynchronous half of retiring: observer/coordinator shutdown and
    /// journal purge for exactly the coordinator the fence retired.
    private func finishRetiring(_ retired: RetiredSession) async {
        await retired.resources?.observer.stop()
        if let current = retired.coordinator {
            await current.stop()
            retired.resources?.recentRequest.forget()
            await retired.resources?.journal.clear()
            sessionLock.withLock { retiringSessions -= 1; refreshMicrophoneCheckLocked() }
        } else {
            sessionLock.withLock { refreshMicrophoneCheckLocked() }
        }
    }

    private func retireSession() async -> (hadSession: Bool, generation: UInt64) {
        let retired = fenceRetireSession()
        await finishRetiring(retired)
        return (retired.coordinator != nil, retired.generation)
    }

    /// Restart only if no newer stop/settings mutation superseded this reload.
    public func reloadConfiguration() async {
        let retired = await retireSession()
        if retired.hadSession { await ensureSession(expectedGeneration: retired.generation) }
    }

    private func ensureSession(expectedGeneration: UInt64? = nil, expectedActivationEpoch: UInt64? = nil) async {
        let candidate = sessionLock.withLock { () -> (Foundation.UUID, WindowsSessionBoundary)? in
            if let expectedActivationEpoch, !sessionGate.acceptsActivation(epoch: expectedActivationEpoch) { return nil }
            guard sessionAvailable, session == nil, retiringSessions == 0, !settingsChanging,
                  expectedGeneration == nil || expectedGeneration == sessionGeneration else { return nil }
            let id = Foundation.UUID(), boundary = WindowsSessionBoundary(generation: sessionGeneration)
            uiHost?.setMicrophoneCheckEligible(false)
            building[id] = boundary
            return (id, boundary)
        }
        guard let (id, boundary) = candidate else { return }
        let built = await makeSession(boundary: boundary)
        let claimed = sessionLock.withLock { () -> Bool in
            defer { refreshMicrophoneCheckLocked() }
            let stillBuilding = building.removeValue(forKey: id) != nil
            guard stillBuilding, sessionAvailable, session == nil, retiringSessions == 0, !settingsChanging,
                  (expectedActivationEpoch.map { sessionGate.acceptsActivation(epoch: $0) } ?? true),
                  boundary.generation == sessionGeneration,
                  boundary.activate(vision: built.resources.vision) else {
                boundary.revoke()
                return false
            }
            // Discard any parallel build of the same generation. It cannot inherit this claim.
            for other in building.values { other.revoke() }
            building.removeAll()
            session = built.coordinator
            sessionResources = built.resources
            sessionGate.install(boundary)
            return true
        }
        guard claimed else {
            await built.resources.observer.stop()
            return
        }
        let coordinator = built.coordinator
        // A fence may have retired this claim while it was being built or
        // while subscribing; never recover volume, listen or start for it.
        guard boundary.isActive, isSessionAvailable else { return }
        listeningVolume.recover()
        let events = await eventBus.subscribe()
        guard boundary.isActive, isSessionAvailable else { return }
        let monitor = built.resources.listeningMonitor.start { [listeningVolume] in
            for await event in events {
                guard boundary.isActive, !Task.isCancelled else { break }
                guard case let .stateChanged(state) = event else { continue }
                if state == .listening { listeningVolume.listeningBegan() } else { listeningVolume.listeningEnded() }
            }
        }
        guard monitor != nil, boundary.isActive, isSessionAvailable else { return }
        await coordinator.start(monitorVoice: true)
    }

    private func currentSession() -> SessionCoordinator? {
        sessionLock.withLock { session }
    }

    private func makeSession(boundary: WindowsSessionBoundary) async -> (coordinator: SessionCoordinator, resources: SessionResources) {
        // Runtime and Settings derive the effective provider policy from the same resolver.
        let configuration = Self.providerSettingsSnapshot(configurationStore).configuration
        let azure = Self.azureBinding(for: configuration)
        let localVoiceID = WindowsSapiPortugalPreference.storedID()
        // Decide transport once, before model preparation. A failed local
        // request never enters the remote provider branch.
        let localInput = configuration.sessionProviderPolicy == .localOnly ||
            (!azure.stt && !configuration.providers.contains {
                $0.enabled && $0.effectiveKind == .speechToText
            })
        let speech = SpeechLanguage.current()
        let locale = localInput ? speech.localRecognitionLocale() : speech.locale()
        let hasConfiguredSpeechOutput = configuration.providers.contains {
            $0.enabled && $0.effectiveKind == .textToSpeech && configuration.sessionProviderPolicy.select($0) != nil
        }
        let useLocalSapi = WindowsSapiPortugalPreference.useSapi(
            locale: locale, localOnly: configuration.sessionProviderPolicy == .localOnly,
            hasExplicitRemote: hasConfiguredSpeechOutput, storedLocalID: localVoiceID)
        var registryConfiguration = configuration
        if useLocalSapi {
            // Keep the saved provider intact, but do not build, warm or fall
            // back to a hosted speech output for the explicit local choice.
            registryConfiguration.providers.removeAll { $0.effectiveKind == .textToSpeech }
        }
        let registry = await buildRegistry(configuration: registryConfiguration, boundary: boundary)
        // Per-session input driver bound to this exact boundary: a turn
        // from before a lock keeps this driver, whose boundary is revoked
        // forever, so it cannot pass after unlock on a successor session
        // (the shared driver alone could not tell the two turns apart).
        // Its hub hooks stay lazy; only `execute` is used. Release cleanup
        // (`cancelDrag`/`releaseInjectedButton`) remains unfenced.
        let availabilityGate = sessionGate
        let sessionInput = WindowsInputDriver(
            hostPolicy: uiHost == nil ? .headless : .requiresHost,
            beforeVolumeKey: { [listeningVolume] in await listeningVolume.giveBackNow() },
            verifyBoundary: {
                guard boundary.isActive, availabilityGate.isAvailable else { throw CancellationError() }
            })
        // A pre-lock action must not inherit the authorization of the next
        // session. The last check is performed after COM resolves the element.
        let reader = WindowsAccessibilityReader(includeConsoleHostsAsOwn: includeConsoleHostsAsOwn,
            requireWindowScopedSnapshots: true, inputHostPolicy: accessibility.inputHostPolicy,
            mutationAllowed: { boundary.isActive && availabilityGate.isAvailable },
            typedActionLease: { try sessionInput.borrowTypedActionLease() })
        let (router, modelSupportsImages) = await makeRouter(registry: registry, boundary: boundary,
            input: sessionInput, accessibility: reader)
        let selected = configuration.desktopTextSelection().providers.first { $0.enabled && $0.effectiveKind == .generator }
            .flatMap { configuration.sessionProviderPolicy.select($0) }
        let policy = configuration.sessionProviderPolicy
        let imageConsent: @Sendable () -> Bool = {
            guard modelSupportsImages, let provider = selected else { return false }
            if let local = provider.options["localServer"], Self.isLocalPreset(local) {
                return provider.capabilities.contains(.imageInput)
            }
            return policy == .configured && Self.permitsRemoteImages(for: provider)
        }
        let vision = imageConsent()
        let captureGate = boundary.captureGate
        let screen = WindowsScreenSource(protectedFrameProvider: { config in
            try await captureGate.capture(config, reader: reader)
        }, protectedDispatchCheck: { capture in
            imageConsent() && captureGate.maySend(capture, reader: reader)
        }, protectedCaptureAllowed: { boundary.allowsCapture && imageConsent() })
        var observation = ScreenObserverConfiguration()
        observation.notificationsEndWait = false
        observation.includeImageInUpdates = vision
        let observer = ScreenObserver(accessibilityReader: reader, screenSource: screen, configuration: observation)
        let journal = ActionJournal(retainsUndo: false)
        let recentRequest = RecentRequest()
        let executor = ActionExecutor(
            input: sessionInput,
            applications: WindowsKnownFolderSessionController(base: applications, input: sessionInput),
            accessibility: reader,
            eventBus: eventBus,
            applicationResolver: catalog,
            textInserter: WindowsTextInserter(reader: reader),
            pointerGuide: pointerGuide,
            style: { ActionStyle.load() },
            logSink: StderrLogSink()
        )
        let speechToText: any SpeechToTextProvider
        let textToSpeech: (any TextToSpeechProvider)?
        if localInput {
            speechToText = WindowsLocalSpeechEngine.provider(whisper: offlinePortugalDecoder)
        } else if azure.stt {
            let azureRegion = azure.region
            let azureKey = await savedAzureKey(azure)
            if AzureSpeechPortugalConfiguration.isValidRegion(azureRegion), let azureKey {
                let transport = WindowsSessionTransport(boundary: boundary, base: URLSessionTransport(
                    keepAlive: .standard,
                    // Renewal HEADs bypass this wrapper, so the boundary is
                    // re-checked inside the keep-alive before every HEAD:
                    // a revoked session sends nothing more.
                    keepAliveEnvironment: { KeepAliveEnvironment(sessionActive: boundary.isActive) }))
                speechToText = AzureSpeechPortugalSTTProvider(
                    configuration: AzureSpeechPortugalConfiguration(
                        region: azureRegion,
                        apiKey: azureKey,
                        defaultNeuralVoice: azure.voice
                    ),
                    transport: transport
                )
            } else {
                // Explicit Azure STT choice without valid key/region fails closed; never falls back silently.
                speechToText = UnavailableSpeechToTextProvider()
            }
        } else {
            speechToText = await registry.speechToTextProvider() ?? UnavailableSpeechToTextProvider()
        }
        let useAzureSpeech = configuration.sessionProviderPolicy == .configured && azure.tts
        if useAzureSpeech {
            let azureRegion = azure.region
            let azureVoice = azure.voice
            let azureKey = await savedAzureKey(azure)
            if AzureSpeechPortugalConfiguration.isValidRegion(azureRegion), let azureKey {
                let transport = WindowsSessionTransport(boundary: boundary, base: URLSessionTransport(
                    keepAlive: .standard,
                    // Renewal HEADs bypass this wrapper, so the boundary is
                    // re-checked inside the keep-alive before every HEAD:
                    // a revoked session sends nothing more.
                    keepAliveEnvironment: { KeepAliveEnvironment(sessionActive: boundary.isActive) }))
                textToSpeech = AzureSpeechPortugalTTSProvider(
                    configuration: AzureSpeechPortugalConfiguration(
                        region: azureRegion,
                        apiKey: azureKey,
                        defaultNeuralVoice: azureVoice
                    ),
                    transport: transport
                )
            } else {
                // Explicit Azure choice without valid key/region fails closed; never falls back to PT-BR.
                textToSpeech = nil
            }
        } else if useLocalSapi {
            textToSpeech = WindowsSapiTextToSpeechProvider(portugalVoiceID: localVoiceID)
        } else {
            // An explicitly configured remote speech provider is a separate
            // choice; do not silently substitute it or SAPI if it failed.
            textToSpeech = await registry.textToSpeechProvider()
        }
        let voice = VoicePipeline(dependencies: .init(
            audioInput: listening.requests,
            speechToText: speechToText,
            textToSpeech: textToSpeech,
            audioOutput: assistantSpeakers,
            reportPlaybackFailure: true
        ))
        let gate = SafetyStepGate(
            ownProcessIdentity: agentIdentity(),
            preferencesStore: UserDefaultsConfirmationPreferencesStore()
        )
        let coordinator = SessionCoordinator(
            dependencies: .init(
                router: router,
                gate: gate,
                executor: executor,
                observer: observer,
                voice: voice,
                overlay: overlay,
                journal: journal,
                eventBus: eventBus,
                userActivity: filteredActivity(),
                gateContextEnrichmentProvider: SessionGateEnrichment(),
                diagnostics: { WindowsTrace.log($0) },
                frontWaiter: WindowsFrontApplicationWaiter(),
                newItemMenuProbe: WindowsNewItemMenuProbe(
                    reader: reader,
                    isActive: { boundary.isActive && availabilityGate.isAvailable }
                ),
                mediaPlayback: CoreAudioPlaybackProbe(),
                recentRequest: recentRequest,
                // Cheap cached probe, no `sessionLock`: this coordinator's
                // own boundary (revoked at lock, never revived) and the
                // assembly's WTS availability mirror.
                isSessionActive: { boundary.isActive && availabilityGate.isAvailable },
                replySpeechGate: replySpeechGate,
                replyOutputPolicy: configuration.sessionProviderPolicy,
                replyAdmissionCurrent: { [uiHost] admission in uiHost?.replyTicketIsCurrent(admission) ?? true },
                currentSpokenAnswerFailureNotice: liveSpokenAnswerFailureNotice(),
                currentDisplayLanguage: { [order = uiHost?.interfaceLanguageOrder ?? headlessLanguageOrder] in order.confirmed }
            ),
            configuration: sessionConfiguration(locale: locale),
            applicationResolver: catalog
        )
        let resources = SessionResources(boundary: boundary, screen: screen, observer: observer,
                                         journal: journal, recentRequest: recentRequest, locale: locale, vision: vision,
                                         providerPolicy: configuration.sessionProviderPolicy, replyVoice: voice)
        return (coordinator, resources)
    }

    private func buildRegistry(configuration snapshot: ProvidersConfiguration, boundary: WindowsSessionBoundary) async -> ProviderRegistry {
        let factory = ProviderFactory(
            secretStore: WindowsSessionSecrets(boundary: boundary, store: secrets),
            transport: WindowsSessionTransport(boundary: boundary, base: URLSessionTransport(
                    keepAlive: .standard,
                    // Renewal HEADs bypass this wrapper, so the boundary is
                    // re-checked inside the keep-alive before every HEAD:
                    // a revoked session sends nothing more.
                    keepAliveEnvironment: { KeepAliveEnvironment(sessionActive: boundary.isActive) })),
            claudeCodePool: boundary.claudePool(policy: snapshot.sessionProviderPolicy),
            localTransport: WindowsSessionTransport(boundary: boundary, base: URLSessionTransport.forLoopbackModels())
        )
        // A single provider is shown in Windows Settings. Disable any other
        // text generator before looking up credentials or constructing clients.
        var configuration = snapshot.desktopTextSelection()
        // Pass the user's personal words to OpenAI-compatible STT via `prompt` without mutating saved config or logging them.
        let words = PersonalWords.load().words
        if !words.isEmpty {
            let hint = words.joined(separator: ", ")
            for index in configuration.providers.indices
                where configuration.providers[index].type == .openAISpeech
                && configuration.providers[index].effectiveKind == .speechToText
                && (configuration.providers[index].options["prompt"]?.isEmpty ?? true) {
                configuration.providers[index].options["prompt"] = hint
            }
        }
        let result = await factory.build(configuration: configuration)
        for issue in result.issues {
            WindowsTrace.log("provider \(issue.providerID.rawValue): \(issue.kind.rawValue) \(issue.message)")
        }
        return result.registry
    }

    private func makeRouter(registry: ProviderRegistry, boundary: WindowsSessionBoundary,
                            input: WindowsInputDriver, accessibility: WindowsAccessibilityReader) async -> (any TurnRouter, Bool) {
        let gate = sessionGate
        var fastPathConfig = FastPathConfig.default
        // Windows aliases: spoken pt-BR/en names -> exe names the installed-app
        // catalog also lists as alternate names.
        fastPathConfig.appAliases["calculadora"] = "calc.exe"
        fastPathConfig.appAliases["calculator"] = "calc.exe"
        fastPathConfig.appAliases["bloco de notas"] = "notepad.exe"
        fastPathConfig.appAliases["notepad"] = "notepad.exe"
        fastPathConfig.systemFolders = WindowsApplicationController.systemFolders
        // "abre o X": a short name that is no installed app opens the site the browsers' history knows by it.
        let sites = BrowserHistorySites.shared
        if PrivacySettings.isUsingBrowserHistory() { sites.setupFinished() }
        let resolver = DefaultBrowserApplicationResolver(
            base: catalog, defaultBrowser: WindowsApplicationController.defaultBrowser,
            knownSite: { sites.site(named: $0) }, firstKnownSitesArrived: { await sites.firstIndexArrived() },
            isRunning: WindowsApplicationController.isRunning)
        let fastPath = FastPathEngine(config: fastPathConfig, appResolver: resolver)

        let rawDecision = await registry.decisionProvider(requiring: [.decisionChoice, .decisionNoul])
        let decision: (any DecisionProvider)? = rawDecision.map { WindowsTextOnlyDecision(base: $0) }
        let generators = await registry.generatorProviders(requiring: [.textGeneration, .streamingOutput])
        let generator = generators.first
        // Internal switch, off by default: with no text model the Jev steps
        // the request over options built from the screen.
        let jevOnly = decision.flatMap { provider -> JevOnlyPlanner? in
            guard JevOnlySettings.isEnabled() else { return nil }
            return JevOnlyPlanner(decision: provider, fastPath: fastPath, onMetrics: { metrics in
                let ms = { (d: Duration?) in d.map { Int(Double($0.components.seconds) * 1000 + Double($0.components.attoseconds) / 1e15) } ?? -1 }
                let outcome = metrics.kind == .failed ? "error" : "ok"
                let imageFields = metrics.decisionDuration == nil ? "" : " hasImage=false imageBytes=0 outcome=\(outcome)"
                WindowsTrace.log("jevonly: kind=\(metrics.kind.rawValue) clause=\(metrics.clauseIndex + 1)/\(metrics.clauseCount) "
                    + "options=\(metrics.optionCount) build_ms=\(ms(metrics.buildDuration)) "
                    + "decision_ms=\(ms(metrics.decisionDuration)) total_ms=\(ms(metrics.totalDuration))\(imageFields)")
            })
        }
        WindowsTrace.log("router: decision=\(decision?.id.rawValue ?? "none") "
            + "planner=[\(generators.map(\.id.rawValue).joined(separator: ", "))] jevonly=\(jevOnly != nil)")
        var engine = TurnRouterEngine(
            fastPath: fastPath,
            decisionProvider: decision,
            generator: generator,
            plannerPromptBuilder: PlannerPromptBuilder(),
            planParser: StreamingPlanParser(configuration: StreamingPlanParserConfiguration(isWindows: true)),
            jevOnly: jevOnly
        )
        engine.onPlannerCall = { report in WindowsTrace.log(report.logLine) }
        engine.onDecisionCall = { report in WindowsTrace.log(report.logLine) }
        engine.onSpeculation = { event in WindowsTrace.log(event.logLine) }
        // Implicit closed-menu discovery stays blocked, even for an inherited window. Explicit, visible menu elements use the action executor.
        let menuCommand = WindowsMenuCommand(
            reader: accessibility,
            hostPolicy: accessibility.inputHostPolicy,
            isActive: { boundary.isActive && gate.isAvailable }
        )
        engine.menuCommand = menuCommand
        // A final transcript and session/window identity are not a grant to
        // change a focused control. Named tabs visible in the authorised tree
        // still use the ordinary gated action executor. If the strip cannot
        // be verified, do not instantiate a native reader/input adapter or
        // substitute a planner, a URL, a menu lookup, or raw key events.
        engine.visibleTabsOnly = true
        // The planner is told which of the apps named in the request exist here and whether they are open.
        engine.citedApplications = CitedApplicationFinder(
            applications: resolver, openBundleIDs: { WindowsApplicationController.openIdentities() })
        engine.onScreenIntent = { report in WindowsTrace.log(report.logLine) }
        engine.onOrdinalGiveUp = { report in WindowsTrace.log(report.logLine) }
        engine.onStageText = { stage, text in ShortcutTrace.transcripts.record(stage, text) }
        // The fallback planner uses the primary generator's capabilities.
        let vision = generator?.capabilities.contains(.imageInput) == true
        return (WindowsInvokedRouter(engine: engine, agent: agentIdentity(), boundary: boundary), vision)
    }

    private static let imageConsentKey = "Lumiere.remoteImageDestination.v1"

    /// Identity of a selected recipient; only the random credential reference,
    /// never its value. A different model, origin, provider or key cannot inherit consent.
    private static func imageDestination(_ entry: ConfiguredProvider) -> [String: String]? {
        guard entry.effectiveKind == .generator, entry.options["localServer"] == nil,
              entry.type != .claudeCodeSubscription, !entry.model.isEmpty,
              let raw = entry.baseURL, let url = ConfigurationValidator.normalizeBaseURL(raw),
              url.scheme?.lowercased() == "https" else { return nil }
        return ["provider": entry.id.rawValue, "type": entry.type.rawValue,
                "address": url.absoluteString, "model": entry.model, "reference": entry.secretRef?.name ?? ""]
    }

    private static func permitsRemoteImages(for entry: ConfiguredProvider) -> Bool {
        guard let destination = imageDestination(entry),
              let stored = UserDefaults.standard.dictionary(forKey: imageConsentKey) as? [String: String] else { return false }
        return destination == stored
    }

    private static func spokenAnswerFailureNotice(language: InterfaceLanguage) -> String {
        InterfaceText.localized(
            "Não foi possível ler a resposta em voz alta. Verifica a voz nas Definições e a saída de som do Windows.",
            english: "Couldn't read this answer aloud. Check the voice in Settings and your Windows audio output.",
            language: language)
    }

    private func liveSpokenAnswerFailureNotice() -> (@Sendable () -> String)? {
        // Capture the acknowledged ordering object, not the UI host, an
        // optimistic persisted preference or the session's original language.
        // Headless callers retain their existing static configuration fallback.
        guard let order = uiHost?.interfaceLanguageOrder else { return nil }
        return { Self.spokenAnswerFailureNotice(language: order.confirmed) }
    }

    private func sessionConfiguration(locale: String) -> SessionCoordinatorConfiguration {
        // The extra notice is displayed only; it is never synthesised or sent to a provider.
        return SessionCoordinatorConfiguration(
            defaultLocale: locale, // The live reply gate, not a session snapshot, controls speech.
            requireVerifiedActionWindow: true, requiresVerifiedUndo: true,
            spokenAnswerFailureNotice: Self.spokenAnswerFailureNotice(language: .current()),
            retiresScopedVoiceOnExplicitReplacement: true
        )
    }

    private func agentIdentity() -> AgentProcessIdentity {
        var names: Set<String> = ["Lumiere", "lumiere", "lumiere-win", "LumiereWinApp"]
        if includeConsoleHostsAsOwn {
            names.formUnion(["WindowsTerminal", "Windows Terminal", "conhost", "OpenConsole",
                             "pwsh", "powershell", "cmd", "Command Prompt"])
        }
        return AgentProcessIdentity(
            pids: accessibility.ownProcessIDs,
            bundleIDPrefixes: ["dev.lumiere"],
            processNames: names.sorted()
        )
    }

    /// Real user input for the interrupt detector, minus clicks that land on
    /// our own overlay windows (pill, confirmation card, invocation bar).
    private func filteredActivity() -> AsyncStream<UserInputEvent> {
        let withPoint = input.userActivityWithPoint
        let overlay = self.uiOverlay
        return AsyncStream { continuation in
            let task = Task {
                for await (event, point) in withPoint {
                    if let point, overlay?.isOwnPoint(point) == true { continue }
                    continuation.yield(event)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - High-level API

    /// Runs one finalized text turn to completion (typed into the invocation
    /// bar path uses `FastPathEngine.typedProviderID` so it is always
    /// addressed to the assistant).
    public func submitText(_ text: String, admission: WindowsExplicitActivationTicket? = nil,
                           objectiveAdmission: UInt64? = nil) async {
        guard let epoch = activationEpoch(admission: admission) else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        // The desktop shell owns preview presentation before lazy session construction. A
        // direct/non-GUI caller must never treat an unsupported dry run as permission to act.
        guard WindowsTypedPlanPreview.parse(text) == nil, WindowsLatencyCommand.parse(text) == nil else { return }
        // This written shortcut is local even if malformed. Never send its text
        // to an LLM or start a coordinator, voice capture or a screen capture.
        if let guide = WindowsReadOnlyGuide.parse(trimmed) {
            guard let admission, let ticket = objectiveAdmission, ticket != 0, let host = uiHost,
                  admission.isCurrent, await canPresentTraining(), admission.isCurrent,
                  sessionGate.acceptsActivation(epoch: epoch) else { return }
            guard case .target = guide, let scope = host.localGuideScope(ticket),
                  let app = try? await accessibility.frontmostApplication(),
                  app.pid == scope.pid, !KnownApplications.isPasswordManager(app.bundleID, name: app.name) else {
                host.presentLocalGuide(.unavailable, admission: ticket)
                return
            }
            let valid: @Sendable () -> Bool = { [sessionGate] in
                admission.isCurrent && sessionGate.acceptsActivation(epoch: epoch) && host.localGuideScope(ticket) == scope
            }
            guard valid() else { return }
            var query = AccessibilityQuery(app: app, maxElements: 320, maxDepth: 24,
                                          interactiveOnly: false, includeOffscreen: false)
            query.record = .nothing
            let snapshot = try? await accessibility.snapshot(query, selectedWindow: scope.token, readAllowed: valid)
            guard !Task.isCancelled, valid() else { return }
            let result = snapshot.map { WindowsReadOnlyGuide.resolve(guide, in: $0, scope: scope) } ?? .unavailable
            host.presentLocalGuide(result, admission: ticket)
            return
        }

        // The extra observation permission is one typed task, one original physical window.
        // Never reinterpret a refused local command as an ordinary provider prompt.
        var request = trimmed
        var livePermit: (window: WindowCaptureIdentity, valid: @Sendable () -> Bool)?
        if let command = WindowsLiveVisionCommand.parse(text) {
            guard let admission, admission.isCurrent, let ticket = objectiveAdmission, ticket != 0,
                  let host = uiHost else { return }
            guard case let .request(body) = command, let scope = host.localGuideScope(ticket) else {
                host.presentLiveVisionUnavailable(admission: ticket)
                return
            }
            request = body
            livePermit = (scope, { [sessionGate] in
                admission.isCurrent && sessionGate.acceptsActivation(epoch: epoch)
                    && WindowsInteractiveDesktop.isCurrent()
                    && host.localGuideScope(ticket) == scope
            })
            guard livePermit?.valid() == true else { return }
        }

        // Explicit activation: building the coordinator starts voice
        // monitoring, which may open the microphone, so clear the
        // suspension latches before `ensureSession` (available only).
        guard await resumeAfterExplicitActivation(epoch: epoch),
              (admission?.isCurrent ?? true) else { return }
        await ensureSession(expectedActivationEpoch: epoch)
        guard admission?.isCurrent ?? true else { return }
        // Re-check the exact admitted epoch under the claim lock: a later
        // active coordinator is not proof this invocation survived a fence.
        guard let (session, resources) = sessionLock.withLock({ () -> (SessionCoordinator, SessionResources)? in
            guard sessionAvailable, sessionGate.acceptsActivation(epoch: epoch), let session, let sessionResources,
                  sessionResources.boundary.isActive else { return nil }
            return (session, sessionResources)
        }) else { return }
        let now = Date()
        let transcript = Transcript(
            id: Foundation.UUID(),
            text: request,
            isFinal: true,
            locale: resources.locale,
            startedAt: now,
            updatedAt: now,
            providerID: FastPathEngine.typedProviderID
        )
        // A newer real input may have been admitted during the final claim-to-actor hop.
        // Carry the original native admission through that hop and any re-entrant
        // pre-turn checks; the coordinator also rejects descending native ticket order.
        let explicitInputCurrent = nativeInputValidity(admission)
        if let permit = livePermit {
            let (screen, observer, boundary) = (resources.screen, resources.observer, resources.boundary)
            guard permit.valid(), resources.vision, screen.isCaptureAllowed,
                  let generation = try? boundary.captureGate.ticket() else {
                if let ticket = objectiveAdmission { uiHost?.presentLiveVisionUnavailable(admission: ticket) }
                return
            }
            let pass = WindowsLiveVisionPass(proof: .init(window: permit.window, generation: generation),
                authorized: {
                    permit.valid() && screen.isCaptureAllowed && (try? boundary.captureGate.ticket()) == generation
                }, interested: { await observer.acceptsTaskVisualSamples },
                changed: { check in await observer.hintVerifiedVisualChange(isCurrent: check) })
            await withTaskCancellationHandler {
                defer { pass.stop() }
                await RequestVisualLifetime.$onRetire.withValue({ pass.stop() }) {
                    await WindowsLiveVisionPass.$current.withValue(pass) {
                        await session.runTurn(transcript: transcript, objectiveAdmission: objectiveAdmission,
                                              explicitInputCurrent: explicitInputCurrent)
                    }
                }
            } onCancel: { pass.stop() }
            return
        }
        // A direct API invocation has no native ticket and therefore no progress pulse.
        await session.runTurn(transcript: transcript,
            objectiveAdmission: objectiveAdmission.flatMap { $0 == 0 ? nil : $0 },
            explicitInputCurrent: explicitInputCurrent)
    }

    /// Starts a voice listening turn. Gated on Windows-session availability
    /// before and after building, so a lock fence during the build cannot
    /// open the microphone on the retired coordinator.
    public func startListening(admission: WindowsExplicitActivationTicket? = nil) async {
        guard let epoch = activationEpoch(admission: admission) else { return }
        await startListening(epoch: epoch, admission: admission)
    }

    private func startListening(epoch: UInt64, admission: WindowsExplicitActivationTicket?, objectiveAdmission: UInt64? = nil, replyAdmission: UInt64? = nil) async {
        // Explicit activation (also the toggle-to-start path): clear the
        // suspension latches before building/beginning, in the same epoch.
        guard (admission?.isCurrent ?? true),
              await resumeAfterExplicitActivation(epoch: epoch),
              (admission?.isCurrent ?? true) else { return }
        await ensureSession(expectedActivationEpoch: epoch)
        guard admission?.isCurrent ?? true else { return }
        let session = sessionLock.withLock { () -> SessionCoordinator? in
            guard sessionAvailable, sessionGate.acceptsActivation(epoch: epoch), let session,
                  sessionResources?.boundary.isActive == true else { return nil }
            return session
        }
        await session?.beginListening(locale: nil, objectiveAdmission: objectiveAdmission, replyAdmission: replyAdmission,
                                      explicitInputCurrent: nativeInputValidity(admission))
    }

    public func vetoContinuousScroll(admission: UInt64, turn: Foundation.UUID, up: Bool) async {
        await currentSession()?.vetoContinuousScroll(admission: admission, turn: turn, up: up)
    }

    /// Stops voice listening (and any active turn) back to idle.
    public func stopListening() async {
        sessionLock.withLock {
            uiHost?.setMicrophoneCheckEligible(false)
            refreshMicrophoneCheckLocked()
        }
        await currentSession()?.interrupt(source: .ui)
    }

    /// Listening when idle/thinking, stopped when listening.
    public func toggleListening(admission: WindowsExplicitActivationTicket? = nil, objectiveAdmission: UInt64? = nil, replyAdmission: UInt64? = nil) async {
        guard let epoch = activationEpoch(admission: admission) else { return }
        let current = sessionLock.withLock { () -> SessionCoordinator? in
            guard sessionAvailable, sessionGate.acceptsActivation(epoch: epoch) else { return nil }
            return session
        }
        if let current, await current.isStartingOrListening {
            guard (admission?.isCurrent ?? true),
                  sessionGate.acceptsActivation(epoch: epoch) else { return }
            // A delayed toggle must not interrupt a newer native capture.
            // Revalidate state and ticket on the exact coordinator actor.
            await current.interruptListeningForNativeGesture(objectiveAdmission: objectiveAdmission, replyAdmission: replyAdmission,
                                                              explicitInputCurrent: nativeInputValidity(admission))
        } else {
            await startListening(epoch: epoch, admission: admission, objectiveAdmission: objectiveAdmission, replyAdmission: replyAdmission)
        }
    }

    /// Immediately interrupts the active turn or listening state.
    public func interrupt() async {
        // Also fence a local diagnostic when Stop is requested through the
        // assembly rather than the native Stop button.
        sessionLock.withLock {
            uiHost?.setMicrophoneCheckEligible(false)
            refreshMicrophoneCheckLocked()
        }
        await currentSession()?.interrupt(source: .ui)
    }

    /// Checks only already existing session state; never constructs a provider, opens
    /// a microphone or reads credentials/settings on behalf of the trainer.
    public func canPresentTraining() async -> Bool {
        guard isSessionAvailable else { return false }
        guard let current = currentSession() else { return true }
        let idle = await current.isIdleForTraining
        return idle && isSessionAvailable
    }

    /// A diagnostic can inspect/mutate only the currently admitted *existing* coordinator.
    /// No lazy factory, settings or ports are accessed. A retired result is never displayed.
    public func applyLatencyControl(_ control: SessionLatencyControl,
                                    admission: any SessionLatencyControlAdmission) async -> SessionLatencyControlResult {
        let claim = sessionLock.withLock { () -> (SessionCoordinator, UInt64)? in
            guard sessionAvailable, let session, sessionResources?.boundary.isActive == true else { return nil }
            return (session, sessionGeneration)
        }
        guard let (current, generation) = claim, !Task.isCancelled else { return .unavailable }
        let result = await current.applyLatencyControl(control, admission: admission)
        let stillCurrent = sessionLock.withLock {
            sessionAvailable && sessionGeneration == generation && session === current && sessionResources?.boundary.isActive == true
        }
        return stillCurrent && !Task.isCancelled ? result : .unavailable
    }

    /// The shell calls this only after the person explicitly stopped real work.
    public func hasOpenVoiceRequest() async -> Bool {
        await currentSession()?.hasOpenVoiceRequest == true
    }

    /// True when the saved configuration has at least one enabled provider.
    public func hasEnabledProviders() async -> Bool {
        let configuration = (try? configurationStore.load()) ?? ProvidersConfiguration(sessionProviderPolicy: .localOnly)
        return configuration.providers.contains { $0.enabled && configuration.sessionProviderPolicy.select($0) != nil }
    }

    /// Current silent-mode flag (settings window toggle).
    public var isSilentMode: Bool {
        replySpeechGate.selection.textOnly
    }

    /// Never constructs an assembly/session and never stops input or a later, permitted utterance.
    public func stopRevokedReply() {
        speakers.stopRevokedReply() // synchronous native stop for a revoked WASAPI slot
        let voice = sessionLock.withLock { sessionResources?.replyVoice }
        if let voice { Task { await voice.stopRevokedReply() } }
    }

    /// The settings window serializes flat string/bool keys; this reads a
    /// string whether the JSON carried a string or a bool/number.
    private static func stringValue(_ object: [String: Any], _ key: String) -> String {
        switch object[key] {
        case let value as String: return value
        case let value as NSNumber: return value.stringValue
        case let value as Bool: return value ? "true" : "false"
        default: return ""
        }
    }

    /// The settings window's label of the person's own Claude plan, used through their Claude Code.
    private static let claudeSubscriptionLabel = "Claude (assinatura)"
    private static let openRouterLabel = "OpenRouter"
    private static let openCodeLabel = "OpenCode"
    private static let openCodeGoLabel = "OpenCode (Plano Go)"

    private static func sharedKeyService(forProviderLabel label: String) -> SharedKeyService? {
        switch label {
        case "QuebraGalho", "QuebraGalho (Anthropic)": return .quebraGalho
        case openCodeLabel, openCodeGoLabel: return .openCode
        default: return nil
        }
    }

    private static func boolValue(_ object: [String: Any], _ key: String) -> Bool {
        switch object[key] {
        case let value as Bool: return value
        case let value as String: return ["true", "1", "yes"].contains(value.lowercased())
        case let value as NSNumber: return value.boolValue
        default: return false
        }
    }

    // MARK: - Settings window support

    /// Absence on first launch is not a damaged installation. Any other read or decode
    /// failure is unavailable (not necessarily corrupt): never use a previous remote
    /// choice or claim that this protective fallback was successfully saved.
    enum ProviderSettingsReadState: String { case notConfigured, loaded, unavailable }

    static func providerSettingsSnapshot(_ store: ConfigurationStore)
        -> (configuration: ProvidersConfiguration, state: ProviderSettingsReadState) {
        do {
            if let saved = try store.loadIfPresent() { return (saved, .loaded) }
            return (ProvidersConfiguration(sessionProviderPolicy: .localOnly), .notConfigured)
        } catch {
            return (ProvidersConfiguration(sessionProviderPolicy: .localOnly), .unavailable)
        }
    }

    /// Flat JSON describing the current configuration for
    /// `WindowsUIHost.showSettings`.
    public func settingsStateJSON() async -> String {
        sessionLock.withLock { refreshMicrophoneCheckLocked() }
        let snapshot = Self.providerSettingsSnapshot(configurationStore)
        let configuration = snapshot.configuration
        let active = configuration.desktopTextSelection().providers.filter(\.enabled).compactMap { configuration.sessionProviderPolicy.select($0) }
        let primary = active.first { $0.effectiveKind == .generator }
        let speech = active.first {
            $0.enabled && $0.type == .openAISpeech && $0.effectiveKind == .speechToText
        }
        let azure = Self.azureBinding(for: configuration)
        let localVoiceID = WindowsSapiPortugalPreference.storedID()
        let remoteVoiceSelected = configuration.sessionProviderPolicy == .configured
            && localVoiceID == nil && active.contains { $0.effectiveKind == .textToSpeech }
        let portugalVoiceInventory = await WindowsSapiPortugalVoices.inventory()
        // "none" is a real offline choice: no service, key lookup, endpoint or model.
        var providerType = "none"
        var baseURL = ""
        var model = ""
        var hasApiKey = false
        var shareForDecision = false
        if let primary {
            if let server = primary.options["localServer"], Self.isLocalPreset(server) {
                providerType = server.lowercased()
            } else if primary.openCodePlan == .go {
                providerType = Self.openCodeGoLabel
            } else if primary.openCodePlan == .balance {
                providerType = Self.openCodeLabel
            } else if primary.id.rawValue == "quebragalho"
                || (primary.type == .openAICompatible && primary.baseURL?.host?.lowercased() == "api.quebragalho.dev") {
                providerType = "QuebraGalho"
            } else if primary.id.rawValue == "quebragalho-anthropic"
                || (primary.type == .anthropic && primary.baseURL?.host?.lowercased() == "api.quebragalho.dev") {
                providerType = "QuebraGalho (Anthropic)"
            } else if primary.type == .claudeCodeSubscription {
                providerType = Self.claudeSubscriptionLabel
            } else if primary.type == .openAICompatible,
                      primary.baseURL?.host?.lowercased() == "openrouter.ai" {
                providerType = Self.openRouterLabel
            } else {
                providerType = primary.type.rawValue
            }
            baseURL = primary.baseURL?.absoluteString ?? ""
            model = primary.model
            if configuration.mayUseSavedKey(primary), let ref = primary.secretRef {
                hasApiKey = (try? await secrets.secret(for: ref)) != nil
            }
            if let service = Self.sharedKeyService(forProviderLabel: providerType) {
                shareForDecision = configuration.providers.contains {
                    $0.enabled && $0.sharedKeyService == service && $0.functionGroup == .decision
                }
            }
        }
        let azureHasKey = configuration.sessionProviderPolicy == .configured ? (await savedAzureKey(azure)) != nil : false
        var object: [String: Any] = [
            "providerType": providerType,
            "sessionProviderPolicy": configuration.sessionProviderPolicy.rawValue,
            "configurationReadState": snapshot.state.rawValue,
            "supportsVision": primary?.capabilities.contains(.imageInput) ?? false,
            "allowRemoteVision": configuration.sessionProviderPolicy == .configured &&
                (primary.map { Self.permitsRemoteImages(for: $0) } ?? false),
            "baseURL": baseURL,
            "model": model,
            "hasApiKey": hasApiKey,
            "shareForDecision": shareForDecision,
            "sttEnabled": speech != nil,
            // Per-engine eligibility, never the saved engine's availability
            // reused as Whisper's. Approval/model checks still run on an
            // explicit listen; opening Settings never opens a microphone.
            "localWhisperAvailable": offlinePortugalDecoder != nil && WindowsWhisperLocalPreference.permitsBundledBase(),
            "localParakeetAvailable": WindowsLocalSpeechEngine.runtimeAvailable,
            "localFluidAvailable": WindowsLocalSpeechEngine.runtimeAvailable,
            "localRegionalDualAvailable": WindowsLocalSpeechEngine.dualRuntimeAvailable,
            "localSpeechEngine": WindowsLocalSpeechEngine.displayedEngine(),
            "localTransducerRuntimeAvailable": WindowsLocalSpeechEngine.runtimeAvailable,
            "sttModel": speech?.model ?? "",
            "personalWords": PersonalWords.load().words.joined(separator: ", "),
            "silentMode": isSilentMode,
            "interfaceLanguage": (uiHost?.interfaceLanguageOrder.confirmed ?? .current(in: interfaceDefaults)).rawValue,
            "speechLanguage": SpeechLanguage.current().rawValue,
            "microphoneEndpointID": WindowsMicrophonePreference.storedID(),
            "sapiPortugalVoiceID": localVoiceID ?? "",
            "sapiPortugalRemoteSelected": remoteVoiceSelected,
            "sapiPortugalVoices": portugalVoiceInventory.entries.map { ["id": $0.id, "name": $0.name] },
            "sapiPortugalInventoryComplete": portugalVoiceInventory.isComplete,
            "azureSpeechEnabled": configuration.sessionProviderPolicy == .configured && azure.tts,
            "azureSpeechSttEnabled": configuration.sessionProviderPolicy == .configured && azure.stt,
            "azureSpeechRegion": azure.region,
            "azureSpeechVoice": azure.voice.rawValue,
            "azureSpeechHasKey": azureHasKey,
            "whisperModelProfile": WindowsWhisperLocalPreference.profileForDisplay(),
            "whisperModelDirectory": WindowsWhisperLocalPreference.modelDirectory(),
            "useBrowserHistory": PrivacySettings.isUsingBrowserHistory(),
            "lowersSound": ListeningVolume.rule()(),
        ]
        let hardware = await WindowsHardwareProfileProvider().current()
        let memoryGB = hardware.physicalMemoryBytes / 1_000_000_000
        let osVersion = "\(hardware.osVersion.major).\(hardware.osVersion.minor).\(hardware.osVersion.patch)"
        object["hardwareSummary"] = "\(hardware.chip) - \(hardware.architecture) - \(memoryGB) GB - \(hardware.osName) \(osVersion)"
        // Stable display identity travels with this fixed local state; neither
        // value is a channel configuration or a request to check for updates.
        object["updateChannelStatusKind"] = "signedChannelNotConfigured"
        object["updateChannelStatus"] = WindowsUpdateEngine.unconfiguredChannelStatus
        object["permissionsSummary"] = await permissionsSummary()
        // The on-disk snapshot above is for a new session. Do not relabel an
        // earlier installed provider lifetime, whose configuration is immutable.
        if let policy = sessionLock.withLock({
            sessionResources.flatMap { $0.boundary.isActive ? $0.providerPolicy : nil }
        }) {
            object["currentSessionProviderPolicy"] = policy.rawValue
        }
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let json = String(data: data, encoding: .utf8) else { return "{}" }
        return json
    }

    private func permissionsSummary() async -> String {
        let provider = WindowsPermissionsProvider()
        var parts: [String] = []
        for permission in Permission.allCases {
            let status = await provider.status(permission)
            parts.append("\(permission.rawValue): \(status.rawValue)")
        }
        return parts.joined(separator: ", ")
    }

    private static func azureBinding(for configuration: ProvidersConfiguration) -> WindowsAzureSpeechBinding {
        // Old settings migrate only on a successful save. Local mode can never revive old consent.
        var value = configuration.windowsAzureSpeech ?? WindowsAzureSpeechBinding(
            tts: WindowsAzureSpeechPreference.isEnabled(), stt: WindowsAzureSpeechPreference.isSttEnabled(),
            region: WindowsAzureSpeechPreference.region(), voice: WindowsAzureSpeechPreference.voice(),
            secretRef: WindowsAzureSpeechBinding.legacyRef
        )
        if configuration.sessionProviderPolicy != .configured { value.tts = false; value.stt = false }
        return value
    }

    private func savedAzureKey(_ binding: WindowsAzureSpeechBinding) async -> Secret? {
        guard let ref = binding.secretRef, WindowsAzureSpeechBinding.isSpeechReference(ref) else { return nil }
        return try? await secrets.secret(for: ref)
    }

    private func commitProviderAndSpeech(
        _ configuration: ProvidersConfiguration, newKey: Secret?, prior: WindowsAzureSpeechBinding
    ) async throws {
        let next = configuration.windowsAzureSpeech?.secretRef
        var staged: SecretRef?
        if let newKey {
            guard let next, next != prior.secretRef, next != WindowsAzureSpeechBinding.legacyRef,
                  WindowsAzureSpeechBinding.isSpeechReference(next),
                  try await secrets.secret(for: next) == nil else {
                throw LumiereError.invalidInput("Não foi possível reservar uma referência para a chave.")
            }
            try await secrets.setSecret(newKey, for: next)
            staged = next
        }
        do {
            // The new ref, both speech opt-ins, region and provider policy take effect in one atomic rename.
            try configurationStore.save(configuration)
        } catch {
            if let staged { try? await secrets.removeSecret(for: staged) }
            throw error
        }
        if let old = prior.secretRef, old != next, WindowsAzureSpeechBinding.isSpeechReference(old) {
            try? await secrets.removeSecret(for: old)
        }
    }

    /// Localise only app-owned display strings, never provider names, user data or wire values.
    /// Persistence can briefly stage a candidate locale which is later rolled back.
    /// GUI and headless Settings render from the last acknowledged state only.
    private var settingsDisplayLanguage: InterfaceLanguage {
        (uiHost?.interfaceLanguageOrder ?? headlessLanguageOrder).confirmed
    }

    private func settingsText(_ source: String) -> WindowsSettingsCaption {
        .reviewed(source: source, language: settingsDisplayLanguage)
    }

    private static let interfaceRequestKey = "interfaceLanguageRequestID"

    private static func interfaceRequestID(_ object: [String: Any]) -> UInt64? {
        guard object.count == 2, object[InterfaceLanguage.defaultsKey] != nil,
              let raw = object[interfaceRequestKey] as? String, (1...20).contains(raw.utf8.count),
              let first = raw.utf8.first, (49...57).contains(first),
              raw.utf8.allSatisfy({ (48...57).contains($0) }), let id = UInt64(raw) else { return nil }
        return id
    }

    /// Used by the shell to send the same authoritative receipt if native admission is refused.
    public static func interfaceLanguageRequestID(in json: String) -> UInt64? {
        // A full settings form may contain secrets; this path neither logs nor retains any payload.
        guard json.utf8.count <= 256, let object = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] else { return nil }
        return interfaceRequestID(object)
    }

    /// Only this acknowledged, two-field, physically submitted gesture writes the locale.
    /// It neither starts nor stops a session, accesses credentials, changes speech, nor
    /// revokes or grants an unrelated permission. An unsuccessful save echoes the old value.
    private func saveInterfaceLanguage(_ language: InterfaceLanguage?, requestID: UInt64,
                                       admission: WindowsExplicitActivationTicket?) {
        let order = uiHost?.interfaceLanguageOrder ?? headlessLanguageOrder
        if uiHost == nil { guard order.note(requestID) else { return } }
        order.serializePersistence {
            guard order.isCurrent(requestID), !Task.isCancelled, let language,
                  let epoch = activationEpoch(admission: admission) else { return }
            func maySave() -> Bool {
                sessionAvailable && !settingsTests.isSaving && sessionGate.acceptsActivation(epoch: epoch)
            }
            guard sessionLock.withLock({ maySave() }) else { return }
            let key = InterfaceLanguage.defaultsKey
            let previous = interfaceDefaults.object(forKey: key)
            InterfaceLanguage.save(language, in: interfaceDefaults)
            // IO may be slow. Never hold the Win32 callback lock or session/WTS fence
            // while synchronizing. A later gesture/lock during IO must win or roll back.
            let flushed = interfaceDefaults.synchronize()
            if flushed, !Task.isCancelled, admission?.isCurrent ?? true,
               sessionLock.withLock({ maySave() && order.confirm(requestID, language: language) }) { return }
            if let previous { interfaceDefaults.set(previous, forKey: key) }
            else { interfaceDefaults.removeObject(forKey: key) }
            _ = interfaceDefaults.synchronize()
        }
        // Never relabel optimistically. The Win32 handler ignores late receipts.
        uiHost?.reconcileInterfaceLanguage(requestID: requestID)
    }

    /// Applies the settings window's saved JSON: silent mode, the primary
    /// provider entry (type/base URL/model/API key) and the optional
    /// speech-to-text entry. Then reloads the running session.
    public func applySettings(json: String, admission: WindowsExplicitActivationTicket? = nil) async {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], !object.isEmpty else { return }
        let hasInterfaceLanguage = object[InterfaceLanguage.defaultsKey] != nil
        let requestedLanguage = (object[InterfaceLanguage.defaultsKey] as? String).flatMap(InterfaceLanguage.init(rawValue:))
        if object[Self.interfaceRequestKey] != nil || (hasInterfaceLanguage && object["providerType"] == nil) {
            guard json.utf8.count <= 256, let requestID = Self.interfaceRequestID(object) else { return }
            saveInterfaceLanguage(requestedLanguage, requestID: requestID, admission: admission)
            return
        }
        guard let settingsEpoch = activationEpoch(admission: admission) else { return }
        // A Save must not paint an unrelated or newer dialog. Missing/invalid
        // IDs suppress only its paint, never alter its admission or data path.
        let presentationID=WindowsSettingsSavePresentation.id(object["settingsSavePresentationID"])
        func reportSave(message: WindowsSettingsCaption, ok: Bool, terminal: Bool = true) {
            guard let presentationID else { return }
            uiHost?.settingsSetSaveReceipt(requestID: presentationID, message: message, ok: ok, terminal: terminal)
        }
        guard sessionLock.withLock({
            guard sessionAvailable, sessionGate.acceptsActivation(epoch: settingsEpoch) else { return false }
            let cancelledTest = settingsTests.hasTest
            guard settingsTests.beginSave() else {
                reportSave(message: WindowsSettingsSavePresentation.busy(in: settingsDisplayLanguage), ok: false)
                return false
            }
            uiHost?.setMicrophoneCheckEligible(false)
            if cancelledTest {
                reportSave(message: settingsText("Teste cancelado devido à alteração das definições."), ok: false, terminal: false)
            }
            return true
        }) else { return }
        defer { sessionLock.withLock { settingsTests.endSave(); refreshMicrophoneCheckLocked() } }
        // Old snapshots/providers/locale are no longer eligible while this save is in progress,
        // even if validation fails. A new invocation later reads one committed configuration.
        // A failed or interrupted settings save can never leave old image
        // access in force. Only the exact, successfully saved destination below
        // can regain access; no provider gets it by declaring a capability.
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: Self.imageConsentKey)
        let historyChoice = object["useBrowserHistory"].map { ($0 as? Bool) == true }
        let requestedWhisperProfile = (object["whisperModelProfile"] as? String).flatMap(WindowsWhisperModelProfile.init(rawValue:))
        let requestedWhisperDirectory = object["whisperModelDirectory"] as? String
        // Revocations apply even when a later validation fails. A new opt-in waits
        // for the provider configuration to commit; an invalid form must not index history.
        if historyChoice == false {
            PrivacySettings(useBrowserHistory: false).save()
            BrowserHistorySites.shared.withdrawConsent()
        }
        _ = defaults.synchronize()
        func acknowledgeSaved(_ message: String) {
            if historyChoice == true {
                PrivacySettings(useBrowserHistory: true).save()
                BrowserHistorySites.shared.setupFinished()
            }
            if let requestedWhisperProfile {
                WindowsWhisperLocalPreference.setModelProfile(requestedWhisperProfile)
            }
            if let requestedWhisperDirectory {
                WindowsWhisperLocalPreference.setModelDirectory(requestedWhisperDirectory)
            }
            // swift-corelibs Foundation may defer writing defaults on Windows.
            // Provider JSON and credentials use their own existing writers.
            let flushed = defaults.synchronize()
            reportSave(message: settingsText(flushed ? message :
                "O fornecedor foi guardado, mas não foi possível confirmar a gravação das preferências."), ok: flushed)
        }
        await stop()
        // As with other invalid full forms, privacy revocations and Stop already applied.
        // Never touch providers, credentials, preferred voice or display language on this error.
        // An older full form may echo the committed code; it cannot replace a newer
        // language-only gesture. Invalid or stale echoes abort the rest of that save.
        guard !hasInterfaceLanguage || requestedLanguage == InterfaceLanguage.current(in: interfaceDefaults) else {
            reportSave(message: settingsText("Não consegui guardar a preferência. Mantive a anterior."), ok: false)
            return
        }
        // Never translate an unknown profile, external path or wrong-typed draft to base.
        // Perform this check after revocations and Stop, before any provider writes.
        guard (object["whisperModelProfile"] == nil || requestedWhisperProfile == .base),
              (object["whisperModelDirectory"] == nil || requestedWhisperDirectory == "") else {
            reportSave(message: settingsText("Este perfil ou pasta não corresponde ao modelo de voz incluído. Não foram guardados."), ok: false)
            return
        }
        // A fresh install is allowed to create defaults. A corrupt, inaccessible
        // or newer-version file is not an empty configuration: refuse to erase
        // it, without reviving the old session or any consent revoked above.
        var configuration: ProvidersConfiguration
        do {
            configuration = try configurationStore.loadIfPresent() ?? ProvidersConfiguration(sessionProviderPolicy: .localOnly)
        } catch {
            reportSave(message: settingsText("Não foi possível ler a configuração guardada. O ficheiro foi preservado; restaura uma cópia válida antes de guardar novamente."), ok: false)
            return
        }
        // The native UI omits this field when it was not explicitly changed.
        // Validate it before any settings change and save only after a
        // successful configuration write. A prior missing token is retained.
        var requestedMicrophone: String?
        if object["microphoneEndpointID"] != nil {
            guard let raw = object["microphoneEndpointID"] as? String,
                  raw.isEmpty || WindowsMicrophonePreference.available(raw) else {
                reportSave(message: settingsText("O microfone escolhido está indisponível. Escolhe outro ou escreve o pedido."), ok: false)
                return
            }
            requestedMicrophone = raw
        }
        var requestedLocalVoiceID: String?
        if object["sapiPortugalVoiceID"] != nil {
            guard let raw = object["sapiPortugalVoiceID"] as? String else {
                reportSave(message: settingsText("A seleção de voz local é inválida."), ok: false); return
            }
            let previous = WindowsSapiPortugalPreference.storedID()
            let installed: [WindowsSapiPortugalVoice]
            if raw.isEmpty || previous.map({ $0.utf8.elementsEqual(raw.utf8) }) == true {
                installed = []
            } else {
                installed = await WindowsSapiPortugalVoices.installed()
            }
            guard WindowsSapiPortugalPreference.accepts(raw, previous: previous, installed: installed) else {
                reportSave(message: settingsText("A voz local PT-PT selecionada já não está disponível."), ok: false); return
            }
            requestedLocalVoiceID = raw
        }
        // A stale full Settings draft may never override the dedicated live response control.
        if let raw = object["speechLanguage"] as? String, let language = SpeechLanguage(rawValue: raw) {
            UserDefaults.standard.set(language.rawValue, forKey: SpeechLanguage.defaultsKey)
        }
        if object["lowersSound"] != nil {
            UserDefaults.standard.set(Self.boolValue(object, "lowersSound"), forKey: ListeningVolume.enabledKey)
        }
        if object["personalWords"] != nil {
            let rawWords = Self.stringValue(object, "personalWords")
            let entries = rawWords.split(whereSeparator: { $0 == "," || $0.isNewline }).map(String.init)
            PersonalWords(entries).save()
        }
        let model = Self.stringValue(object, "model").trimmingCharacters(in: .whitespacesAndNewlines)
        // Without the person's yes to the risk nothing about the provider changes.
        let label = Self.stringValue(object, "providerType")
        guard let policy = Self.draftPolicy(object) else {
            reportSave(message: settingsText("Modo de fornecedor desconhecido. Nada foi alterado nos fornecedores."), ok: false)
            return
        }
        // The field is absent unless the person explicitly changes the local STT selector.
        var requestedEngine: String?
        if object["localSpeechEngine"] != nil {
            guard let raw = object["localSpeechEngine"] as? String,
                  policy == .localOnly,
                  WindowsLocalSpeechEngine.canSelect(raw) else {
                reportSave(message: settingsText("Este motor local não está disponível nesta versão. Nada foi alterado nos fornecedores."), ok: false)
                return
            }
            requestedEngine = raw
        }
        // A draft may read its existing key, but it never writes to the vault or changes consent.
        let priorAzure = Self.azureBinding(for: configuration)
        var azure = priorAzure
        let cloud = policy == .configured
        azure.tts = cloud && (object["azureSpeechEnabled"] != nil ? Self.boolValue(object, "azureSpeechEnabled") : priorAzure.tts)
        azure.stt = cloud && (object["azureSpeechSttEnabled"] != nil ? Self.boolValue(object, "azureSpeechSttEnabled") : priorAzure.stt)
        let region = Self.stringValue(object, "azureSpeechRegion").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let voice = Self.stringValue(object, "azureSpeechVoice").trimmingCharacters(in: .whitespacesAndNewlines)
        if cloud && !region.isEmpty {
            guard AzureSpeechPortugalConfiguration.isValidRegion(region) else {
                reportSave(message: settingsText("Região Azure Speech inválida. Nada foi guardado."), ok: false); return
            }
            if region != azure.region { azure.secretRef = nil }
            azure.region = region
        }
        if cloud && !voice.isEmpty {
            guard let selected = AzureNeuralVoice.resolve(voice) else {
                reportSave(message: settingsText("Voz Azure desconhecida. Nada foi guardado."), ok: false); return
            }
            azure.voice = selected
        }
        let rawAzure = Self.stringValue(object, "azureSpeechKey").trimmingCharacters(in: .whitespacesAndNewlines)
        var newAzureKey: Secret?
        if azure.tts || azure.stt {
            if !rawAzure.isEmpty {
                azure.secretRef = SecretRef(name: "az" + String(UInt64.random(in: 100_000_000_000_000_000...999_999_999_999_999_999)))
                newAzureKey = Secret(rawAzure)
            } else if await savedAzureKey(azure) == nil {
                reportSave(message: settingsText("Não existe uma chave Azure Speech para esta região. Nada foi guardado."), ok: false); return
            }
        }
        configuration.windowsAzureSpeech = azure
        configuration.sessionProviderPolicy = policy
        if label == "none" || Self.isLocalPreset(label) {
            var selected: ConfiguredProvider?
            if label != "none" {
                guard let entry = Self.localEntry(from: object) else {
                    reportSave(message: settingsText(Self.localValidationNotice), ok: false)
                    return
                }
                selected = entry
            }
            // A single selection never revives a cached remote, secret, vision fallback or STT.
            // Keep unrelated presets inert so a later explicit choice can reuse them.
            for index in configuration.providers.indices { configuration.providers[index].enabled = false }
            if let selected {
                configuration.providers.removeAll { $0.id == selected.id }
                configuration.providers.append(selected)
            }
            do { try await commitProviderAndSpeech(configuration, newKey: newAzureKey, prior: priorAzure) } catch {
                reportSave(message: settingsText("Não foi possível guardar a configuração do fornecedor."), ok: false)
                return
            }
            if let requestedMicrophone {
                UserDefaults.standard.set(requestedMicrophone, forKey: WindowsMicrophonePreference.key)
            }
            if let requestedLocalVoiceID {
                UserDefaults.standard.set(requestedLocalVoiceID, forKey: WindowsSapiPortugalPreference.key)
            }
            if let requestedEngine {
                WindowsLocalSpeechEngine.persistExplicitSelection(requestedEngine, defaults: defaults)
            }
            // Changing the policy does not prewarm or start the new model.
            acknowledgeSaved("Definições guardadas.")
            return
        }
        guard policy == .configured else {
            reportSave(message: settingsText("O modo local não permite fornecedores remotos. Nada foi enviado."), ok: false)
            return
        }
        guard Self.isSelectableProvider(label), !model.isEmpty else {
            reportSave(message: settingsText("Escolha um fornecedor e indique o modelo. Nada foi enviado."), ok: false)
            return
        }
        if label == Self.claudeSubscriptionLabel, !acceptsClaudeRisk() {
            reportSave(message: WindowsSettingsCaption.fixed(language: settingsDisplayLanguage) {
                ClaudeCodeError.riskNotAccepted.interfaceMessage(language: $0)
            }, ok: false)
            return
        }
        guard var provider = buildConfiguredProvider(from: object),
              ConfigurationValidator.validate(provider) == nil else {
            reportSave(message: settingsText("Endereço ou configuração do fornecedor inválidos."), ok: false)
            return
        }
        let previous = configuration
        var keyText = Self.stringValue(object, "apiKey").trimmingCharacters(in: .whitespacesAndNewlines)
        let wantsRemoteImages = object["allowRemoteVision"] as? Bool == true
        if provider.openCodePlan == .go {
            let requestID = Self.stringValue(object, "catalogRequestID")
            if !requestID.isEmpty {
                let models = sessionLock.withLock { goCatalog?.requestID == requestID ? goCatalog?.models : nil }
                if wantsRemoteImages { provider.capabilities.insert(.imageInput) }
                guard let fitted = models?.selectingGoModel(for: provider) else {
                    reportSave(message: settingsText("Actualiza a lista em «Modelos Go» e escolhe um modelo disponível."), ok: false)
                    return
                }
                provider = fitted
            } else if let saved = previous.providers.first(where: {
                $0.openCodePlan == .go && $0.id == provider.id && $0.model == provider.model
            }) {
                // A form can still hold the very key just saved. It is not a
                // replacement when it matches the authorised saved reference.
                // Compare as opaque secrets; never include either in a report.
                if !keyText.isEmpty {
                    guard let ref = Self.savedReference(for: saved, in: previous),
                          let existing = try? await secrets.secret(for: ref), existing == Secret(keyText) else {
                        reportSave(message: settingsText("Mudaste a chave. Consulta «Modelos Go» com a nova chave antes de guardar."), ok: false)
                        return
                    }
                    keyText = ""
                }
                // Editing voice or display offline must not change the stored
                // protocol of an existing, deliberately selected Go model.
                provider.type = saved.type
                provider.baseURL = saved.baseURL
                provider.options = saved.options
                provider.limits = saved.limits
                provider.capabilities = saved.capabilities
            } else {
                reportSave(message: settingsText("Carrega em «Modelos Go» e escolhe um modelo do teu plano antes de guardar. Se mudaste a chave, consulta a lista novamente."), ok: false)
                return
            }
        }
        if wantsRemoteImages && (!provider.capabilities.contains(.imageInput) || Self.imageDestination(provider) == nil) {
            reportSave(message: settingsText("Este modelo não anuncia suporte para imagens ou não tem um destino HTTPS explícito. Desactiva o envio de capturas ou escolhe outro modelo."), ok: false)
            return
        }
        // Never consult the vault by the form's label or trust its hasApiKey flag.
        // An existing reference belongs to its saved provider AND origin.
        let knownRef = Self.savedReference(for: provider, in: previous)
        if !keyText.isEmpty {
            guard provider.type != .claudeCodeSubscription, provider.baseURL?.scheme?.lowercased() == "https" else {
                reportSave(message: settingsText("Só é possível associar uma chave a um endereço HTTPS explícito."), ok: false)
                return
            }
            // Write-once, non-secret slot id. A failed save or change of origin
            // cannot rebind the secret used by the still-running configuration.
            provider.secretRef = Self.freshCredentialReference()
        } else {
            guard knownRef != nil || !Self.hasSavedBinding(for: provider, in: previous) else {
                reportSave(message: settingsText(Self.changedOriginNotice), ok: false)
                return
            }
            provider.secretRef = knownRef
        }
        configuration.providers.removeAll {
            ["primary", "quebragalho", "quebragalho-anthropic", "opencode", "ollama", "lmstudio"].contains($0.id.rawValue)
                || $0.type == .claudeCodeSubscription
        }
        // A saved choice cannot leave an older generator around as a fallback.
        for index in configuration.providers.indices where configuration.providers[index].effectiveKind == .generator {
            configuration.providers[index].enabled = false
        }
        configuration.providers.append(provider)
        if object["shareForDecision"] != nil {
            configuration.providers.removeAll { ["quebragalho-decision", "opencode-decision"].contains($0.id.rawValue) }
            if Self.boolValue(object, "shareForDecision"), let service = Self.sharedKeyService(forProviderLabel: label) {
                var decision = configuration.entry(turningOn: .decision, of: service, plan: provider.openCodePlan)
                guard provider.sharesOrigin(with: decision) else {
                    reportSave(message: settingsText("A decisão usa outra origem. A chave não foi partilhada."), ok: false)
                    return
                }
                decision.secretRef = provider.secretRef
                configuration.providers.append(decision)
            }
        }
        let sttEnabled = Self.boolValue(object, "sttEnabled")
        let sttModel = Self.stringValue(object, "sttModel").trimmingCharacters(in: .whitespacesAndNewlines)
        // The Claude plan has no address and no key to lend to speech: a recognizer already set up stays as it is.
        let keepsSpeech = label == Self.claudeSubscriptionLabel && sttEnabled
        if !keepsSpeech {
            configuration.providers.removeAll { $0.type == .openAISpeech && $0.effectiveKind == .speechToText }
        }
        if sttEnabled, !sttModel.isEmpty, !keepsSpeech {
            // Derive speech from the resolved generator, never from a second form address.
            guard let base = provider.baseURL, base.scheme?.lowercased() == "https" else {
                reportSave(message: settingsText("A transcrição remota exige um destino HTTPS explícito."), ok: false)
                return
            }
            configuration.providers.append(ConfiguredProvider(
                id: ProviderID(rawValue: "primary-stt"),
                type: .openAISpeech,
                capabilities: [.speechToText, .audioInput],
                priority: 1,
                enabled: true,
                baseURL: base,
                model: sttModel,
                secretRef: provider.secretRef,
                options: ["kind": "speechToText"]
            ))
        }
        guard (try? ConfigurationValidator.validate(configuration)) != nil else {
            reportSave(message: settingsText("A configuração do fornecedor é inválida. A chave não foi alterada."), ok: false)
            return
        }
        if !keyText.isEmpty, let ref = provider.secretRef {
            do {
                guard !previous.providers.contains(where: { $0.secretRef == ref }), try await secrets.secret(for: ref) == nil else {
                    reportSave(message: settingsText("Não foi criada uma referência livre para a chave. Tente novamente."), ok: false)
                    return
                }
                try await secrets.setSecret(Secret(keyText), for: ref)
            } catch {
                reportSave(message: settingsText("Não foi possível guardar a chave no Gestor de Credenciais."), ok: false)
                return
            }
        }
        do { try await commitProviderAndSpeech(configuration, newKey: newAzureKey, prior: priorAzure) } catch {
            if !keyText.isEmpty, let ref = provider.secretRef { try? await secrets.removeSecret(for: ref) }
            reportSave(message: settingsText("Não foi possível guardar a configuração do fornecedor."), ok: false)
            return
        }
        if let requestedMicrophone {
            UserDefaults.standard.set(requestedMicrophone, forKey: WindowsMicrophonePreference.key)
        }
        if let requestedLocalVoiceID {
            UserDefaults.standard.set(requestedLocalVoiceID, forKey: WindowsSapiPortugalPreference.key)
        }
        if wantsRemoteImages, provider.capabilities.contains(.imageInput),
           let destination = Self.imageDestination(provider) {
            UserDefaults.standard.set(destination, forKey: Self.imageConsentKey)
        }
        let message = !keyText.isEmpty ? "Definições guardadas. A chave ficou no Gestor de Credenciais do Windows."
            : provider.secretRef != nil ? "Definições guardadas. A chave não foi alterada." : "Definições guardadas."
        acknowledgeSaved(message)
        // The next user invocation creates the new session, never the settings window.
    }

    /// Test seam to seed an explicit Go catalog response without performing network I/O.
    internal func seedGoCatalogForTesting(requestID: String, models: [ProviderModelInfo]) {
        sessionLock.withLock {
            goCatalog = (requestID, models)
        }
    }

    /// Populates only the visible Go selector on an explicit click. No inference,
    /// automatic model choice, account balance request or cross-provider key use.
    public func listGoModels(json: String, admission: WindowsExplicitActivationTicket? = nil) async {
        guard let epoch = activationEpoch(admission: admission) else { return }
        guard let data = json.data(using: .utf8),
              let form = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        let requestID = Self.stringValue(form, "catalogRequestID")
        guard !requestID.isEmpty, requestID.utf8.count <= 20,
              requestID.utf8.allSatisfy({ (48...57).contains($0) }) else { return }
        guard let boundary = sessionLock.withLock({ () -> WindowsSessionBoundary? in
            let observed = sessionGate.snapshot
            guard sessionAvailable, observed.available, epoch == observed.epoch else { return nil }
            goCatalog = nil
            defer { refreshMicrophoneCheckLocked() }
            guard let test = settingsTests.beginAuthorizedTest(generation: sessionGeneration,
                available: sessionAvailable && observed.available, expectedEpoch: epoch, observedEpoch: observed.epoch) else {
                uiHost?.settingsSetGoModels(requestID: requestID, idsJSON: "[]", message: settingsText("A guardar definições. Volta a abrir a lista quando terminar."))
                return nil
            }
            return test
        }) else { return }
        defer { sessionLock.withLock { settingsTests.finishTest(boundary); refreshMicrophoneCheckLocked() } }
        func report(_ message: WindowsSettingsCaption, models: [ProviderModelInfo] = []) {
            let ids = models.map(\.id)
            guard let data = try? JSONSerialization.data(withJSONObject: ids),
                  let json = String(data: data, encoding: .utf8) else { return }
            sessionLock.withLock {
                guard settingsTests.accepts(boundary), !Task.isCancelled else { return }
                if !models.isEmpty { goCatalog = (requestID, models) }
                uiHost?.settingsSetGoModels(requestID: requestID, idsJSON: json, message: message)
            }
        }
        guard Self.stringValue(form, "providerType") == Self.openCodeGoLabel,
              Self.draftPolicy(form) == .configured,
              let saved = try? configurationStore.load(), saved.sessionProviderPolicy == .configured else {
            report(settingsText("Para permitir o catálogo, guarda primeiro o modo configurado com «Sem fornecedor». Depois escolhe OpenCode Go. Não foi feita qualquer ligação."))
            return
        }
        // The current model may be empty: the purpose of this request is to
        // choose one. This placeholder is not saved or sent as an inference.
        var entry = ConfiguredProvider.openCode(model: "catalog-only").paid(by: .go)
        entry.secretRef = nil
        let typedKey = Self.stringValue(form, "apiKey").trimmingCharacters(in: .whitespacesAndNewlines)
        let token: (ref: SecretRef, secret: Secret)
        if !typedKey.isEmpty {
            token = (SecretRef(name: "windows-draft"), Secret(typedKey))
        } else if let ref = Self.savedReference(for: entry, in: saved),
                  let value = try? await WindowsSessionSecrets(boundary: boundary, store: secrets).secret(for: ref) {
            token = (ref, value)
        } else {
            report(settingsText("Não há uma chave disponível para o OpenCode Go."))
            return
        }
        entry.secretRef = token.ref
        guard boundary.isActive, !Task.isCancelled,
              Self.permitsExternalTest(draft: .configured, saved: try? configurationStore.load().sessionProviderPolicy) else { return }
        let tester = ProviderConnectionTester(
            secretStore: WindowsSessionSecrets(boundary: boundary, store: DraftSecretStore(draft: token)),
            transport: WindowsSessionTransport(boundary: boundary, base: URLSessionTransport(keepAlive: nil)))
        switch await tester.listModels(for: entry) {
        case .loaded(let entries):
            // Only printable model identifiers reach the native selector.
            let choices = Array(entries.lazy.filter { entry in
                !entry.id.isEmpty && entry.id.utf8.count <= 256 &&
                    entry.id.utf8.allSatisfy { (33...126).contains($0) }
            }.prefix(512))
            report(settingsText(choices.isEmpty ? "O plano não devolveu modelos de texto compatíveis." :
                       "Só catálogo: não valida subscrição, quota nem custos. Testa a ligação."), models: choices)
        case .unavailable(let result): report(.opaque(result.messagePtBR))
        }
    }

    /// Tests the provider described by the settings JSON without saving it,
    /// then reports the pt-BR result back to the settings window. A key typed
    /// into the (unsaved) password field is overlaid for this request only.
    public func testConnection(json: String, admission: WindowsExplicitActivationTicket? = nil, settingsRequestID: UInt64 = 0) async {
        guard let epoch = activationEpoch(admission: admission) else { return }
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        guard let boundary = sessionLock.withLock({ () -> WindowsSessionBoundary? in
            let observed = sessionGate.snapshot
            guard sessionAvailable, observed.available, epoch == observed.epoch else { return nil }
            defer { refreshMicrophoneCheckLocked() }
            guard let test = settingsTests.beginAuthorizedTest(generation: sessionGeneration,
                available: sessionAvailable && observed.available, expectedEpoch: epoch, observedEpoch: observed.epoch) else {
                uiHost?.settingsSetConnectionReceipt(requestID: settingsRequestID,
                    message: settingsText("A guardar definições. Volte a testar quando terminar."), ok: false)
                return nil
            }
            return test
        }) else { return }
        defer { sessionLock.withLock { settingsTests.finishTest(boundary); refreshMicrophoneCheckLocked() } }
        // Post only a result still belonging to this precise test; a new test/save may
        // have superseded it while a key lookup, HTTP request or auth status was pending.
        func report(_ message: WindowsSettingsCaption, ok: Bool = false) {
            sessionLock.withLock {
                guard settingsTests.accepts(boundary), !Task.isCancelled else { return }
                uiHost?.settingsSetConnectionReceipt(requestID: settingsRequestID, message: message, ok: ok)
            }
        }

        let label = Self.stringValue(object, "providerType")
        guard let policy = Self.draftPolicy(object) else {
            report(settingsText("Modo de fornecedor desconhecido. Nada foi enviado."))
            return
        }
        if Self.isLocalPreset(label) {
            guard let entry = Self.localEntry(from: object),
                  let origin = entry.baseURL,
                  let direct = try? SessionProviderPolicy.strictLoopbackTransport(for: origin) else {
                report(settingsText(Self.localValidationNotice))
                return
            }
            // No vault access, network outside the numeric origin, microphone, or screen.
            let tester = ProviderConnectionTester(
                secretStore: WindowsSessionSecrets(boundary: boundary, store: DraftSecretStore(draft: nil)),
                transport: WindowsSessionTransport(boundary: boundary, base: direct))
            // The person's explicit local test may also inspect whether the selected
            // model is already resident. This is metadata only, never a warm-up.
            let result = await tester.test(entry, includeLocalResidency: true)
            let message = result.localModelResidency.map { residency in
                WindowsSettingsCaption.fixed(language: settingsDisplayLanguage) { residency.interfaceMessage(language: $0) }
            } ?? .opaque(result.messagePtBR)
            report(message, ok: result.isSuccess)
            return
        }

        guard Self.permitsExternalTest(draft: policy, saved: try? configurationStore.load().sessionProviderPolicy) else {
            report(settingsText("Para testar um fornecedor externo, escolha e guarde primeiro o modo configurado."))
            return
        }
        guard Self.isSelectableProvider(label) else {
            report(settingsText("Não foi escolhido um fornecedor."))
            return
        }
        if label == Self.claudeSubscriptionLabel, !acceptsClaudeRisk() {
            report(WindowsSettingsCaption.fixed(language: settingsDisplayLanguage) {
                ClaudeCodeError.riskNotAccepted.interfaceMessage(language: $0)
            })
            return
        }
        guard boundary.isActive, !Task.isCancelled else { return }
        guard let saved = try? configurationStore.load(), saved.sessionProviderPolicy == .configured,
              var entry = buildConfiguredProvider(from: object),
              ConfigurationValidator.validate(entry) == nil else {
            report(settingsText("Confirma o fornecedor, o endereço e o modelo. Não foi enviado nenhum pedido."))
            return
        }
        let apiKey = Self.stringValue(object, "apiKey").trimmingCharacters(in: .whitespacesAndNewlines)
        var draft: (ref: SecretRef, secret: Secret)?
        if !apiKey.isEmpty {
            guard entry.type != .claudeCodeSubscription, entry.baseURL?.scheme?.lowercased() == "https" else {
                report(settingsText("Um teste com chave exige um destino HTTPS explícito."))
                return
            }
            let ref = SecretRef(name: "windows-draft")
            entry.secretRef = ref
            draft = (ref, Secret(apiKey))
        } else if let ref = Self.savedReference(for: entry, in: saved) {
            let guardedVault = WindowsSessionSecrets(boundary: boundary, store: secrets)
            guard let key = try? await guardedVault.secret(for: ref) else {
                report(settingsText("A chave guardada não está disponível."))
                return
            }
            entry.secretRef = ref
            draft = (ref, key)
        } else if Self.hasSavedBinding(for: entry, in: saved) {
            report(settingsText(Self.changedOriginNotice))
            return
        }
        guard boundary.isActive, !Task.isCancelled,
              Self.permitsExternalTest(draft: policy, saved: try? configurationStore.load().sessionProviderPolicy) else { return }
        // A test cannot read unrelated vault entries or write/remove credentials.
        // The lifetime guard is repeated in the transport/command runner, after tester awaits.
        let store = WindowsSessionSecrets(boundary: boundary, store: DraftSecretStore(draft: draft))
        let tester = ProviderConnectionTester(
            secretStore: store,
            transport: WindowsSessionTransport(boundary: boundary, base: URLSessionTransport(keepAlive: nil)),
            claudeCodeDiscovery: ClaudeCodeDiscovery(runner: WindowsSettingsCommandRunner(
                boundary: boundary, base: FoundationClaudeCodeLauncher())))
        let result = await tester.test(entry)
        report(.opaque(result.messagePtBR), ok: result.isSuccess)
    }

    /// The person's yes to using their Claude plan here, asked once, with the notice the Mac app shows. "No" is the default.
    private func acceptsClaudeRisk() -> Bool {
        let consent = ClaudeCodeRiskConsent()
        if consent.isAccepted { return true }
        // This is a physical, visual consent prompt. Resolve its reviewed strings by
        // occurrence; leave both the terms and the default negative answer unchanged.
        let language = settingsDisplayLanguage
        let base = ["pt-PT"]
        let title = InterfaceText.localized(id: "6634358b12a8967d", fallback: ClaudeCodeRiskNotice.title(preferredLanguages: base), language: language)
        let body = InterfaceText.localized(id: "de8355ee62f0d5c3", fallback: ClaudeCodeRiskNotice.body(preferredLanguages: base), language: language)
        let accept = InterfaceText.localized(id: "4d53137148364632", fallback: ClaudeCodeRiskNotice.acceptButton(preferredLanguages: base), language: language)
        let text = body + "\n\n" + accept + "?"
        let answer = MessageBoxW(nil, wideString(text), wideString(title),
                                 UINT(MB_YESNO) | UINT(MB_ICONWARNING) | UINT(MB_DEFBUTTON2) | UINT(MB_SETFOREGROUND) | UINT(MB_TOPMOST))
        guard answer == IDYES else { return false }
        consent.accept()
        return true
    }

    /// Unsaved settings may narrow the active network policy, never widen it.
    static func permitsExternalTest(draft: SessionProviderPolicy, saved: SessionProviderPolicy?) -> Bool {
        draft == .configured && saved == .configured
    }

    private static let localValidationNotice = "Indique um modelo local e um endereço de loopback, sem chave nem transcrição remota."

    private static func isLocalPreset(_ label: String) -> Bool {
        ["ollama", "lmstudio"].contains(label.lowercased())
    }

    private static func draftPolicy(_ object: [String: Any]) -> SessionProviderPolicy? {
        guard let raw = object["sessionProviderPolicy"] else { return .localOnly }
        guard let name = raw as? String else { return nil }
        return SessionProviderPolicy(rawValue: name)
    }

    /// The same gate applies to both the save button and the unsaved connection test.
    /// A named local preset never accepts credentials, STT or an external server, even in mixed mode.
    static func localEntry(from object: [String: Any]) -> ConfiguredProvider? {
        let label = stringValue(object, "providerType").lowercased()
        let model = stringValue(object, "model").trimmingCharacters(in: .whitespacesAndNewlines)
        guard isLocalPreset(label), !model.isEmpty, stringValue(object, "apiKey").isEmpty,
              !boolValue(object, "hasApiKey"), !boolValue(object, "sttEnabled") else { return nil }
        let vision = object["supportsVision"] as? Bool == true
        var entry = label == "ollama"
            ? ConfiguredProvider.ollama(model: model, enabled: true, supportsVision: vision)
            : ConfiguredProvider.lmStudio(model: model, enabled: true, supportsVision: vision)
        let raw = stringValue(object, "baseURL").trimmingCharacters(in: .whitespacesAndNewlines)
        if !raw.isEmpty {
            guard let url = URL(string: raw) else { return nil }
            entry.baseURL = url
        }
        return SessionProviderPolicy.localOnly.select(entry)
    }

    private static let changedOriginNotice = "O destino da chave mudou. Introduza uma chave para o novo endereço ou mantenha o anterior."

    private static func matchingProvider(_ saved: ConfiguredProvider, _ candidate: ConfiguredProvider) -> Bool {
        saved.id == candidate.id && (saved.type == candidate.type || (saved.openCodePlan != nil && candidate.openCodePlan != nil))
    }

    static func hasSavedBinding(for candidate: ConfiguredProvider, in configuration: ProvidersConfiguration) -> Bool {
        configuration.providers.contains { matchingProvider($0, candidate) && $0.secretRef != nil }
    }

    static func savedReference(for candidate: ConfiguredProvider, in configuration: ProvidersConfiguration) -> SecretRef? {
        guard candidate.baseURL?.scheme?.lowercased() == "https" else { return nil }
        for owner in configuration.providers where matchingProvider(owner, candidate) && owner.sharesOrigin(with: candidate) {
            var resolved = candidate
            resolved.secretRef = owner.secretRef
            // Includes disabled owners: an ambiguous binding must not send a key.
            if configuration.mayUseSavedKey(resolved) { return resolved.secretRef }
        }
        return nil
    }

    /// Non-secret slot identifier, not key material. Kept short for the strict schema.
    private static func freshCredentialReference() -> SecretRef {
        SecretRef(name: "w" + String(UInt64.random(in: 100_000_000_000_000_000...999_999_999_999_999_999)))
    }

    private static func isSelectableProvider(_ label: String) -> Bool {
        ["QuebraGalho", "QuebraGalho (Anthropic)", openCodeLabel, openCodeGoLabel, openRouterLabel,
         claudeSubscriptionLabel, "openAICompatible", "anthropic", "gemini", "jev"].contains(label)
    }

    /// Constructs the selected service without authorising any stored credential.
    private func buildConfiguredProvider(from object: [String: Any]) -> ConfiguredProvider? {
        let label = Self.stringValue(object, "providerType")
        let model = Self.stringValue(object, "model").trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isSelectableProvider(label), !model.isEmpty else { return nil }
        let baseURLText = Self.stringValue(object, "baseURL").trimmingCharacters(in: .whitespacesAndNewlines)
        let parsedBaseURL = baseURLText.isEmpty ? nil : URL(string: baseURLText)
        if !baseURLText.isEmpty {
            guard let parsedBaseURL, ConfigurationValidator.normalizeBaseURL(parsedBaseURL) != nil,
                  ConfigurationValidator.validateBaseURL(parsedBaseURL, for: .openAICompatible) == nil else { return nil }
        }

        switch label {
        case "QuebraGalho":
            var provider = ConfiguredProvider.quebraGalho(model: model, priority: 85, enabled: true)
            if let parsedBaseURL, parsedBaseURL.scheme != nil { provider.baseURL = parsedBaseURL }
            provider.secretRef = nil
            return provider
        case "QuebraGalho (Anthropic)":
            var provider = ConfiguredProvider.quebraGalhoAnthropic(model: model, priority: 84, enabled: true)
            if let parsedBaseURL, parsedBaseURL.scheme != nil { provider.baseURL = parsedBaseURL }
            provider.secretRef = nil
            return provider
        case Self.openCodeLabel, Self.openCodeGoLabel:
            let plan: OpenCodePlan = label == Self.openCodeGoLabel ? .go : .balance
            var provider = ConfiguredProvider.openCode(model: model, priority: 85).paid(by: plan).fitted()
            provider.secretRef = nil
            return provider
        case Self.claudeSubscriptionLabel:
            return .claudeCodeSubscription(model: model, priority: 85)
        default:
            let providerType = ConfiguredProviderType(rawValue: label) ?? .openAICompatible
            let provider = ConfiguredProvider(
                id: ProviderID(rawValue: "primary"),
                type: providerType,
                capabilities: Self.capabilities(for: providerType),
                priority: 0,
                enabled: true,
                baseURL: parsedBaseURL,
                model: model,
                secretRef: nil
            )
            return provider
        }
    }

    /// Isolated, read-only view of the one key authorised for this test.
    private struct DraftSecretStore: SecretStore {
        let draft: (ref: SecretRef, secret: Secret)?

        func secret(for ref: SecretRef) async throws -> Secret? {
            if let draft, draft.ref == ref { return draft.secret }
            return nil
        }

        func setSecret(_ secret: Secret, for ref: SecretRef) async throws {
            throw LumiereError.unsupported("Um teste não pode guardar credenciais.")
        }

        func removeSecret(for ref: SecretRef) async throws {
            throw LumiereError.unsupported("Um teste não pode apagar credenciais.")
        }
    }

    private static func capabilities(for type: ConfiguredProviderType) -> Set<Capability> {
        switch type {
        case .jev, .geminiDecision:
            return [.decisionChoice, .decisionNoul]
        case .openAISpeech:
            return [.speechToText, .audioInput]
        default:
            return [.textInput, .imageInput, .textGeneration, .streamingOutput]
        }
    }
}

/// User-local opt-in preferences for Azure AI Speech Neural TTS.
/// The subscription key is stored exclusively in Windows Credential Manager (`dev.lumiere.secrets`),
/// never in `providers.json` or source control.
public enum WindowsAzureSpeechPreference {
    public static let enabledKey = "Lumiere.azureSpeechEnabled"
    public static let sttEnabledKey = "Lumiere.azureSpeechSttEnabled"
    public static let regionKey = "Lumiere.azureSpeechRegion"
    public static let voiceKey = "Lumiere.azureSpeechVoice"
    public static let secretRef = SecretRef(name: "azure-speech-tts-key")

    public static func isEnabled() -> Bool {
        UserDefaults.standard.bool(forKey: enabledKey)
    }

    public static func isSttEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: sttEnabledKey)
    }

    public static func setSttEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: sttEnabledKey)
    }

    public static func region() -> String {
        let stored = UserDefaults.standard.string(forKey: regionKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        return AzureSpeechPortugalConfiguration.isValidRegion(stored) ? stored : "francecentral"
    }

    public static func voice() -> AzureNeuralVoice {
        let stored = UserDefaults.standard.string(forKey: voiceKey)
        return AzureNeuralVoice.resolve(stored) ?? .ptPTRaquel
    }

    public static func save(enabled: Bool, region: String, voice: AzureNeuralVoice) {
        UserDefaults.standard.set(enabled, forKey: enabledKey)
        if AzureSpeechPortugalConfiguration.isValidRegion(region) {
            UserDefaults.standard.set(region.lowercased(), forKey: regionKey)
        }
        UserDefaults.standard.set(voice.rawValue, forKey: voiceKey)
    }
}

/// Native request IDs are positive, monotonic for this instance of the shell,
/// and explicitly registered in callback order before launching an async save.
final class WindowsInterfaceLanguageOrder: @unchecked Sendable {
    private let stateLock = NSLock()
    // Only asynchronous save workers acquire this lock; native callbacks never do.
    private let persistenceLock = NSLock()
    private var latest: UInt64 = 0
    private var saved: InterfaceLanguage

    init(initial: InterfaceLanguage) { saved = initial }
    var confirmed: InterfaceLanguage { stateLock.withLock { saved } }

    @discardableResult func note(_ id: UInt64) -> Bool {
        stateLock.withLock {
            guard id > latest else { return false }
            latest = id
            return true
        }
    }

    func isCurrent(_ id: UInt64) -> Bool {
        stateLock.withLock { id != 0 && id == latest }
    }

    func confirm(_ id: UInt64, language: InterfaceLanguage) -> Bool {
        stateLock.withLock {
            guard id != 0 && id == latest else { return false }
            saved = language
            return true
        }
    }

    func serializePersistence(_ work: () -> Void) { persistenceLock.withLock { work() } }
}
