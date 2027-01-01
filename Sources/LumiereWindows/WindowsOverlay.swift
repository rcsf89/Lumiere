import CWinNative
import Foundation
import LumiereCore
import LumierePlatform
import LumiereRuntime

/// One action delivered by the native Win32 shell (tray menu, global hotkey,
/// invocation bar, settings window, pill buttons).
public enum WindowsUIAction: Sendable, Equatable {
    /// Pill "Parar" button or tray "Parar agente".
    case stopRequested
    /// Pill confirmation card button; `requestID` matches `ConfirmationRequest.id`.
    case confirmationResolved(requestID: String, approved: Bool)
    /// Explicit global invocation shortcut; the notification area works without one.
    case hotkeyPressed
    /// Text submitted in the invocation bar.
    case invocationTextSubmitted(String, objectiveAdmission: UInt64 = 0)
    /// Invocation bar "Falar" button.
    case invocationVoiceToggle
    case admittedVoiceToggle(UInt64)
    /// A generic accessible voice toggle carries presentation identity only, no progress/effect ticket.
    case replyOnlyVoiceToggle(UInt64)
    case vetoScroll(admission: UInt64, turn: Foundation.UUID, up: Bool)
    /// Tray "Configuracoes...".
    case openSettings(requestID: UInt64, onboarding: Bool)
    /// Tray "Sair".
    case quitRequested
    /// Settings window "Salvar"; payload is the serialized form JSON.
    case settingsSaved(json: String)
    /// Settings window "Testar conexao"; payload is the serialized form JSON.
    case settingsTestConnection(json: String, requestID: UInt64 = 0)
    /// Explicit, read-only catalogue request; not a model invocation.
    case settingsListGoModels(json: String)
    /// The native tray sends a closed preset name, never an arbitrary key chord.
    case changeInvocationShortcut(String)
    /// Invocation bar cancelled with Esc.
    case invocationCancelled
    /// A response preference only. Does not select an input device or authorize recording.
    case chooseReplyOutput(textOnly: Bool)
    /// Explicit training menu: native request nonce plus a fixed scenario, never user text.
    case trainingRequested(requestID: UInt64, scenario: TrainingScenario)
    /// WTS session availability: `false` when the session is locked, logged
    /// off, disconnected or terminated (or WTS registration failed, which is
    /// fail-closed); `true` only once it is known active again. Delivered
    /// once at startup, then on every change.
    case sessionAvailabilityChanged(Bool)
}

/// Used under the host's handler lock. Fresh subscribers cannot perform work
/// before the native UI thread reports their current session; stop and quit
/// remain available. No status is replayed from the subscribing thread.
struct WindowsUIActionAdmission {
    private var available = false

    mutating func permits(_ action: WindowsUIAction) -> Bool {
        switch action {
        case .sessionAvailabilityChanged(let value):
            available = value
            return true
        case .stopRequested, .quitRequested:
            return true
        default:
            return available
        }
    }
}

/// A strong borrow spans the entire native call, without holding the admission lock.
final class WindowsNativeLeaseSlot<Resource: AnyObject>: @unchecked Sendable {
    private let lock = NSLock()
    private var resource: Resource?
    private var closed = false

    func install(_ value: Resource) {
        lock.withLock {
            guard !closed, resource == nil else { return }
            resource = value
        }
    }

    var isOpen: Bool { lock.withLock { resource != nil } }

    func borrow<Result>(_ body: (Resource) -> Result) -> Result? {
        guard let value = lock.withLock({ resource }) else { return nil }
        return withExtendedLifetime(value) { body(value) }
    }

    func close() {
        let retired: Resource? = lock.withLock {
            closed = true
            let previous = resource
            resource = nil
            return previous
        }
        // Never run the resource destructor under the admission lock (callbacks may re-enter).
        withExtendedLifetime(retired) {}
    }
}

private final class WindowsNativeUILease {
    let handle: UnsafeMutableRawPointer
    init(_ handle: UnsafeMutableRawPointer) { self.handle = handle }
    deinit { lumiere_win_ui_stop(handle) }
}

// The C engine owns this weak receiver until both its host and its UI thread have finished.
private final class WindowsUIReceiver {
    weak var owner: WindowsUIHost?
    init(_ owner: WindowsUIHost) { self.owner = owner }
}

/// Owns the native Win32 UI thread created by `lumiere_win_ui_start`.
///
/// Every `lumiere_win_ui_*` entry point is safe to call from any thread:
/// the native side funnels calls through a mutex-protected command queue on
/// its dedicated UI thread. The action callback arrives on that UI thread, so
/// `onAction` handlers must hop to a `Task` before touching actors.
public final class WindowsUIHost: @unchecked Sendable {
    let replySpeechGate = ReplySpeechGate(textOnly: UserDefaults.standard.bool(forKey: WindowsSessionAssembly.silentModeDefaultsKey))
    /// Called only for an admitted native gesture. No session or input device is created.
    public func selectReplyOutput(textOnly: Bool, stopRevoked: () -> Void) {
        replySpeechGate.select(textOnly: textOnly)
        stopRevoked() // Signal WASAPI before persistence or asynchronous paint.
        let selected = replySpeechGate.selection
        UserDefaults.standard.set(selected.textOnly, forKey: WindowsSessionAssembly.silentModeDefaultsKey)
        reconcileReplyOutput()
    }
    private func reconcileReplyOutput() {
        let selected = replySpeechGate.selection
        withHandle { lumiere_win_ui_set_reply_mode($0, selected.textOnly ? 1 : 0, selected.revision) }
    }
    // Independent lock: newer native gestures, even if subsequently denied, supersede
    // older queued saves. No callbacks to the native thread under this lock.
    let interfaceLanguageOrder = WindowsInterfaceLanguageOrder(initial: .current())
    public func noteInterfaceLanguageRequest(_ requestID: UInt64) -> Bool {
        interfaceLanguageOrder.note(requestID)
    }

    /// The native handler ignores a receipt for a superseded request/window.
    /// Zero is reserved for startup and must not supersede a user gesture.
    public func reconcileInterfaceLanguage(requestID: UInt64) {
        let confirmed = interfaceLanguageOrder.confirmed.rawValue
        withHandle { lumiere_win_ui_set_interface_language($0, confirmed, requestID) }
    }
    private let lock = NSLock()
    private let native = WindowsNativeLeaseSlot<WindowsNativeUILease>()
    private var handler: (@Sendable (WindowsUIAction) -> Void)?
    private var actionAdmission = WindowsUIActionAdmission()
    /// All actions, including initial availability, arrive on the native UI thread.
    public var onAction: (@Sendable (WindowsUIAction) -> Void)? {
        get { lock.withLock { handler } }
        set {
            lock.withLock {
                handler = newValue
                actionAdmission = WindowsUIActionAdmission()
            }
            if newValue != nil {
                withHandle { lumiere_win_ui_replay_availability($0) }
            }
        }
    }

    public init(enableShell: Bool = false) {
        let context = Unmanaged.passRetained(WindowsUIReceiver(self)).toOpaque()
        // The native side assumes responsibility for the receiver even if startup fails.
        if let started = lumiere_win_ui_start(enableShell ? 1 : 0, Self.actionCallback, context, Self.releaseContext) {
            native.install(WindowsNativeUILease(started))
            reconcileInterfaceLanguage(requestID: 0)
            reconcileReplyOutput()
        }
    }

    private static let releaseContext: lumiere_win_ui_release_context = { context in
        if let context { Unmanaged<WindowsUIReceiver>.fromOpaque(context).release() }
    }

    deinit {
        stop()
    }

    private static let actionCallback: lumiere_win_ui_action_callback = { actionID, payload, context in
        guard let context else { return }
        let host = Unmanaged<WindowsUIReceiver>.fromOpaque(context).takeUnretainedValue().owner
        host?.dispatch(actionID: Int(actionID), payload: payload)
    }

    private func dispatch(actionID: Int, payload: UnsafePointer<CChar>?) {
        let text = payload.map { String(cString: $0) } ?? ""
        let action: WindowsUIAction
        switch actionID {
        case 1: action = .stopRequested
        case 2: action = .confirmationResolved(requestID: text, approved: true)
        case 3: action = .confirmationResolved(requestID: text, approved: false)
        case 4: action = .hotkeyPressed
        case 5:
            guard let separator = text.firstIndex(of: ":") else { return }
            let prefix = String(text[..<separator])
            guard let ticket = UInt64(prefix), String(ticket) == prefix else { return }
            action = .invocationTextSubmitted(String(text[text.index(after: separator)...]), objectiveAdmission: ticket)
        case 6:
            if text.hasPrefix("read:") {
                let wire = String(text.dropFirst(5))
                guard let ticket = UInt64(wire), ticket != 0, String(ticket) == wire else { return }
                action = .replyOnlyVoiceToggle(ticket)
            } else {
                guard let ticket = UInt64(text), String(ticket) == text else { return }
                action = ticket == 0 ? .invocationVoiceToggle : .admittedVoiceToggle(ticket)
            }
        case 7, 8:
            guard let requestID = UInt64(text), requestID != 0 else { return }
            action = .openSettings(requestID: requestID, onboarding: actionID == 8)
        case 9: action = .quitRequested
        case 10: action = .settingsSaved(json: text)
        case 11:
            guard let separator = text.firstIndex(of: ":") else { return }
            let prefix = String(text[..<separator])
            guard let request = UInt64(prefix), request != 0, String(request) == prefix else { return }
            action = .settingsTestConnection(json: String(text[text.index(after: separator)...]), requestID: request)
        case 12: action = .invocationCancelled
        case 13:
            guard let request = WindowsTrainingPresentation.request(text) else { return }
            action = .trainingRequested(requestID: request.id, scenario: request.scenario)
        case 14: action = .settingsListGoModels(json: text)
        case 44:
            guard text == "text" || text == "voice" else { return }
            action = .chooseReplyOutput(textOnly: text == "text")
        case 43:
            let parts = text.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 3, let ticket = UInt64(parts[0]), ticket != 0, String(ticket) == parts[0],
                  let id = Foundation.UUID(uuidString: String(parts[1])), parts[2] == "up" || parts[2] == "down" else { return }
            action = .vetoScroll(admission: ticket, turn: id, up: parts[2] == "up")
        case 15: action = .changeInvocationShortcut(text)
        case 16:
            switch text {
            case "0": action = .sessionAvailabilityChanged(false)
            case "1": action = .sessionAvailabilityChanged(true)
            default: return
            }
        default: return
        }
        guard native.isOpen else { return }
        let current: (@Sendable (WindowsUIAction) -> Void)? = lock.withLock {
            guard let handler, actionAdmission.permits(action) else { return nil }
            return handler
        }
        // Never hold the host lock while the subscriber runs.
        guard let current else {
            // Return only an authoritative read-only receipt for a dedicated,
            // refused language selection. Do not admit the Settings action or
            // create a session. The newer refusal also supersedes any queued
            // older selection, but an obsolete/duplicate ID cannot emit a receipt.
            if case .settingsSaved(let json) = action,
               let id = WindowsSessionAssembly.interfaceLanguageRequestID(in: json),
               noteInterfaceLanguageRequest(id) {
                reconcileInterfaceLanguage(requestID: id)
            }
            return
        }
        current(action)
    }

    /// False as soon as shutdown closes admission, even if a command is still returning.
    public var isRunning: Bool { native.isOpen }

    /// Reject new calls immediately. Outstanding calls and the UI thread retire independently.
    /// No lock or join is held across a user callback.
    public func stop() {
        native.close()
        onAction = nil
    }

    private func withHandle(_ body: (UnsafeMutableRawPointer) -> Void) {
        _ = native.borrow { body($0.handle) }
    }

    // MARK: - Overlay

    /// `stateCode`: 0=idle, 1=listening, 2=thinking, 3=acting,
    /// 4=awaitingConfirmation, 5=speaking, 6=interrupted, 7=error, 8=completed.
    public func overlayShow(stateCode: Int, title: String? = nil, detail: String? = nil) {
        withHandle { lumiere_win_ui_overlay_show($0, Int32(stateCode), title, detail) }
    }

    fileprivate func overlayTurnState(stateCode: Int, detail: String?, admission: UInt64, generation: UInt64) {
        withHandle { lumiere_win_ui_overlay_turn_state($0, Int32(stateCode), detail, admission, generation) }
    }
    func replyTicketIsCurrent(_ admission: UInt64) -> Bool {
        guard admission != 0 else { return false }
        return native.borrow { lumiere_win_ui_reply_ticket_current($0.handle, admission) == 1 } ?? false
    }

    fileprivate func objectiveProgress(_ event: ObjectiveProgressEvent, turnID: Foundation.UUID, admission: UInt64) {
        withHandle { lumiere_win_ui_objective_progress($0, event.rawValue, turnID.uuidString, admission) }
    }

    public func setAudioLevel(_ level: Float) {
        withHandle { lumiere_win_ui_overlay_set_audio_level($0, level) }
    }

    func localGuideScope(_ admission: UInt64) -> WindowCaptureIdentity? {
        var scope = lumiere_guide_scope()
        var ok = false
        withHandle { ok = lumiere_win_ui_guide_scope($0, admission, &scope) == 1 }
        guard ok, scope.window != 0, let pid = Int32(exactly: scope.pid) else { return nil }
        return WindowCaptureIdentity(pid: pid, token: Int(bitPattern: scope.window),
            frame: Rect(x: Double(scope.left), y: Double(scope.top),
                        width: Double(scope.right) - Double(scope.left), height: Double(scope.bottom) - Double(scope.top)))
    }

    func presentLiveVisionUnavailable(admission: UInt64) {
        withHandle { lumiere_win_ui_present_guide($0, admission, 3, 0, 0, 0, 0) }
    }

    func presentLocalGuide(_ result: WindowsReadOnlyGuide.Response, admission: UInt64) {
        let rect: Rect
        let code: Int32
        switch result {
        case .unavailable: code = 0; rect = Rect(x: 0, y: 0, width: 0, height: 0)
        case .ambiguous: code = 2; rect = Rect(x: 0, y: 0, width: 0, height: 0)
        case let .marked(target): code = 1; rect = target
        }
        withHandle { lumiere_win_ui_present_guide($0, admission, code, rect.minX, rect.minY, rect.size.width, rect.size.height) }
    }

    fileprivate func bindVisualMark(_ scope: VisualMarkScope) {
        withHandle { lumiere_win_ui_bind_visual_mark($0, scope.admission, scope.generation, scope.step) }
    }
    fileprivate func endVisualMark(_ scope: VisualMarkScope) {
        withHandle { lumiere_win_ui_end_visual_mark($0, scope.admission, scope.generation, scope.step) }
    }

    /// `style`: 0=outline, 1=fill, 2=pulse.
    public func overlayHighlight(x: Double, y: Double, width: Double, height: Double, style: Int) {
        let scope = VisualMarkContext.current
        withHandle { lumiere_win_ui_overlay_highlight($0, x, y, width, height, Int32(style),
            scope?.admission ?? 0, scope?.generation ?? 0, scope?.step ?? 0) }
    }

    public func overlayPointerIntent(x: Double, y: Double) {
        let scope = VisualMarkContext.current
        withHandle { lumiere_win_ui_overlay_pointer_intent($0, x, y, scope?.admission ?? 0, scope?.generation ?? 0, scope?.step ?? 0) }
    }

    /// `mode`: 0=hidden, 1=moving, 2=clicking, 3=typing.
    public func pointerUpdate(x: Double, y: Double, mode: Int) {
        let scope = VisualMarkContext.current
        withHandle { lumiere_win_ui_pointer_update($0, x, y, Int32(mode),
            scope?.admission ?? 0, scope?.generation ?? 0, scope?.step ?? 0) }
    }

    public func overlayConfirm(requestID: String, summary: String, risk: String, timeoutSeconds: Int) {
        withHandle {
            lumiere_win_ui_overlay_confirm($0, requestID, summary, risk, Int32(timeoutSeconds))
        }
    }

    public func overlayDismissConfirmation(requestID: String) {
        withHandle { lumiere_win_ui_overlay_dismiss_confirmation($0, requestID) }
    }

    public func overlayConfirmHint(_ text: String) {
        withHandle { lumiere_win_ui_overlay_confirm_hint($0, text) }
    }

    public func overlayConfirmInvitation(_ text: String?) {
        withHandle { lumiere_win_ui_overlay_confirm_invitation($0, text) }
    }

    public func overlayAnswer(_ text: String, isComplete: Bool, admission: UInt64 = 0, generation: UInt64 = 0) {
        withHandle { lumiere_win_ui_overlay_answer($0, text, isComplete ? 1 : 0, admission, generation) }
    }
    fileprivate func bindReplyTurn(admission: UInt64, generation: UInt64, policy: SessionProviderPolicy?) {
        let wire: Int32 = policy == nil ? 0 : policy == .localOnly ? 1 : 2
        withHandle { lumiere_win_ui_bind_reply_turn($0, admission, generation, wire) }
    }

    /// Synchronous, bounded numeric operation only; eligibility is checked by
    /// the native generation-zero ticket, not by reading a window or renderer.
    public func controlNativeReplyLatency(_ control: SessionLatencyControl, admission: UInt64) -> Bool {
        let wire: Int32 = switch control { case .start: 1; case .stop: 2; case .show: 3 }
        var accepted = false
        withHandle { accepted = lumiere_win_ui_reply_latency_control($0, admission, wire) == 1 }
        return accepted
    }

    public func nativeReplyLatency(admission: UInt64) -> WindowsCompositorLatency? {
        var summary = lumiere_reply_latency_summary()
        var accepted = false
        withHandle { accepted = lumiere_win_ui_reply_latency_snapshot($0, admission, &summary) == 1 }
        guard accepted else { return nil }
        return WindowsCompositorLatency(enabled: summary.enabled, retained: summary.retained,
                                        observed: summary.observed, notObserved: summary.not_observed,
                                        p50Ms: summary.p50_ms, p95Ms: summary.p95_ms)
    }

    /// Deny-only session retirement, independent of any UI ticket.
    public func retireNativeReplyLatency() { withHandle { lumiere_win_ui_reply_latency_reset($0) } }

    public func overlayHide() {
        withHandle { lumiere_win_ui_overlay_hide($0) }
    }

    /// True when `(x, y)` lands on one of our overlay windows (pill, card,
    /// invocation bar). Clicks there must not count as user activity.
    public func isOwnPoint(x: Double, y: Double) -> Bool {
        native.borrow { lumiere_win_ui_is_own_point($0.handle, x, y) != 0 } ?? false
    }

    // MARK: - Invocation bar & settings

    public func showInvocation(focusVoice: Bool) {
        withHandle { lumiere_win_ui_show_invocation($0, focusVoice ? 1 : 0) }
    }

    public func hideInvocation() {
        withHandle { lumiere_win_ui_hide_invocation($0) }
    }

    public func invocationSetStatus(_ status: String) {
        withHandle { lumiere_win_ui_invocation_set_status($0, status) }
    }

    /// `initialStateJSON`: flat JSON object with the keys the settings window
    /// understands (`providerType`, `baseURL`, `model`, `hasApiKey`,
    /// `sttEnabled`, `sttModel`, `silentMode`, `useBrowserHistory`,
    /// `lowersSound`, `hardwareSummary`, `permissionsSummary`).
    /// Separate simulation window: no AgentState, confirmation card or real answer.
    /// Native UI queues the text; it cannot emit an approval from the training window.
    public func showTraining(requestID: UInt64, text: String, isPreview: Bool) {
        withHandle { lumiere_win_ui_show_training($0, String(requestID), text, isPreview ? 1 : 0) }
    }

    public func showSettings(initialStateJSON: String, onboarding: Bool, requestID: UInt64) {
        withHandle { lumiere_win_ui_show_settings($0, initialStateJSON, onboarding ? 1 : 0, requestID) }
    }

    // Atomic native epoch update, not a queued UI command.
    public func microphoneCheckAction(_ begin: Bool) {
        withHandle { lumiere_win_ui_microphone_check_action($0, begin ? 1 : 0) }
    }

    func publishLocalPttSource() {
        let model: Int32
        switch WindowsLocalSpeechEngine(rawValue: WindowsLocalSpeechEngine.savedRaw) {
        case .parakeet: model = 1
        case .fluid: model = 2
        default: model = 0  // No fallback from Whisper, missing or unknown engine.
        }
        let endpoint = WindowsMicrophonePreference.storedID()
        withHandle { handle in endpoint.withCString { lumiere_win_ui_set_ptt_source(handle, model, $0) } }
    }

    func setMicrophoneCheckEligible(_ eligible: Bool) {
        withHandle { lumiere_win_ui_set_microphone_check_eligible($0, eligible ? 1 : 0) }
    }

    public func settingsSetConnectionReceipt(requestID: UInt64, message: String, ok: Bool) {
        guard requestID != 0 else { return }
        withHandle { lumiere_win_ui_settings_set_connection_receipt($0, requestID, message, ok ? 1 : 0) }
    }

    func settingsSetConnectionReceipt(requestID: UInt64, message: WindowsSettingsCaption, ok: Bool) {
        guard requestID != 0 else { return }
        withHandle { handle in message.bytes.withUnsafeBufferPointer { cells in
            lumiere_win_ui_settings_set_connection_receipt_reviewed(handle, requestID, message.fallback,
                cells.baseAddress, cells.count, ok ? 1 : 0)
        } }
    }

    func settingsSetTestResult(message: WindowsSettingsCaption, ok: Bool) {
        withHandle { handle in message.bytes.withUnsafeBufferPointer { cells in
            lumiere_win_ui_settings_set_test_result_reviewed(handle, message.fallback, cells.baseAddress,
                cells.count, ok ? 1 : 0)
        } }
    }

    func settingsSetGoModels(requestID: String, idsJSON: String, message: WindowsSettingsCaption) {
        withHandle { handle in message.bytes.withUnsafeBufferPointer { cells in
            lumiere_win_ui_settings_set_go_models_reviewed(handle, requestID, idsJSON, message.fallback,
                cells.baseAddress, cells.count)
        } }
    }

    func settingsSetSaveReceipt(requestID: UInt64, message: WindowsSettingsCaption, ok: Bool, terminal: Bool) {
        guard requestID != 0 else { return }
        withHandle { handle in message.bytes.withUnsafeBufferPointer { cells in
            lumiere_win_ui_settings_set_save_receipt(handle, requestID, message.fallback,
                cells.baseAddress, cells.count, ok ? 1 : 0, terminal ? 1 : 0)
        } }
    }

    public func settingsSetTestResult(message: String, ok: Bool) {
        withHandle { lumiere_win_ui_settings_set_test_result($0, message, ok ? 1 : 0) }
    }

    public func settingsSetGoModels(requestID: String, idsJSON: String, message: String) {
        withHandle { lumiere_win_ui_settings_set_go_models($0, requestID, idsJSON, message) }
    }

    /// `modifiers`/`vk` are Win32 `MOD_*`/`VK_*` values.
    @discardableResult
    public func setHotkey(modifiers: UInt32, vk: UInt32) -> Bool {
        native.borrow { lumiere_win_ui_set_hotkey($0.handle, modifiers, vk) != 0 } ?? false
    }
}

/// The agent's floating UI: status pill, highlights, pointer guide and
/// interactive confirmations, backed by `WindowsUIHost`.
///
/// In `headless` mode (or with no host) every visual call is a no-op, but
/// `requestConfirmation` still suspends until resolved or expired so the
/// coordinator's own timeout semantics are preserved.
public final class WindowsOverlay: TurnScopedReplyDisplaying, StepScopedMarkDisplaying, ObjectiveProgressDisplaying, @unchecked Sendable {
    public func objectiveProgress(_ event: ObjectiveProgressEvent, turnID: Foundation.UUID, admission: UInt64) {
        lock.withLock {
            guard !headless, sessionAvailable || event == .invalidated else { return }
            host?.objectiveProgress(event, turnID: turnID, admission: admission)
        }
    }

    private let lock = NSLock()
    private let host: WindowsUIHost?
    private let headless: Bool
    /// Called when the pill's stop button (or tray "Parar agente") arrives
    /// through `handleAction`.
    public let onStop: (@Sendable () -> Void)?
    private struct Pending {
        let registration: Foundation.UUID
        let expiresAt: Date
        let continuation: CheckedContinuation<Bool, Never>
        let timeout: Task<Void, Never>
    }
    private var confirmations: [String: Pending] = [:]
    /// False while the Windows session is unavailable (locked / disconnected):
    /// pending confirmations are revoked and new ones refuse to register, so a
    /// question can never be presented to, or answered from, a locked session.
    private var sessionAvailable = true
    /// Bumped on every availability transition. A registration that began in an
    /// earlier epoch (before a revoke, or before the session came back) is
    /// refused even if it reaches the lock after the transition.
    private var confirmationEpoch: UInt64 = 0
    private var presentedQuestion: Foundation.UUID?
    private var invitation: (question: Foundation.UUID, text: String)?
    private var currentHint: String?

    public init(host: WindowsUIHost? = nil, headless: Bool = false, onStop: (@Sendable () -> Void)? = nil) {
        self.host = host
        self.headless = headless
        self.onStop = onStop
    }

    // MARK: - Overlay protocol

    public func show(state: AgentState, detail: String?) async {
        lock.withLock {
            guard sessionAvailable, confirmations.isEmpty, !headless else { return }
            host?.overlayShow(stateCode: Self.stateCode(for: state), detail: detail)
        }
    }

    public func showCompletedTurn() async {
        lock.withLock {
            guard confirmations.isEmpty, !headless else { return }
            // Untracked turns (including voice) cannot prove native admission
            // identity. Preserve the normal state but never emit a generic pulse.
            host?.overlayShow(stateCode: 0)
        }
    }

    public func bindVisualMark(_ scope: VisualMarkScope) {
        lock.withLock {
            guard sessionAvailable, confirmations.isEmpty, !headless else { return }
            host?.bindVisualMark(scope)
        }
    }
    public func endVisualMark(_ scope: VisualMarkScope) {
        // Endpoint matches exact step; an obsolete cleanup is rejected even
        // when an old noncooperative trip finishes after another admission.
        lock.withLock { if let host { host.endVisualMark(scope) } }
    }

    public func highlight(_ rect: Rect, style: HighlightStyle) async {
        let styleCode: Int32
        switch style {
        case .outline: styleCode = 0
        case .fill: styleCode = 1
        case .pulse: styleCode = 2
        }
        host?.overlayHighlight(
            x: rect.origin.x, y: rect.origin.y,
            width: rect.size.width, height: rect.size.height,
            style: Int(styleCode)
        )
    }

    public func showPointerIntent(at point: Point) async {
        host?.overlayPointerIntent(x: point.x, y: point.y)
    }

    public func requestConfirmation(_ request: ConfirmationRequest) async -> Bool {
        let requestID = request.id.uuidString
        let registration = Foundation.UUID()
        let epoch = lock.withLock { confirmationEpoch }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                lock.withLock {
                    let remaining = request.expiresAt.timeIntervalSinceNow
                    guard !Task.isCancelled, remaining > 0, remaining.isFinite, confirmations.isEmpty,
                          sessionAvailable, epoch == confirmationEpoch else {
                        continuation.resume(returning: false)
                        return
                    }
                    // Store the continuation before posting UI, and never replace another question.
                    // Cancellation before this critical section is observed by Task.isCancelled.
                    let timeout = Task { [weak self] in
                        do { try await Task.sleep(for: .seconds(min(remaining, Double(Int32.max)))) }
                        catch { return }
                        self?.resolveConfirmation(id: requestID, registration: registration, approved: false)
                    }
                    confirmations[requestID] = Pending(registration: registration, expiresAt: request.expiresAt,
                                                       continuation: continuation, timeout: timeout)
                    presentedQuestion = request.id
                    currentHint = nil
                    if !headless {
                        host?.overlayConfirm(requestID: requestID, summary: request.summary,
                            risk: Self.riskLabel(request.risk),
                            timeoutSeconds: max(1, Int(min(Double(Int32.max), remaining.rounded(.up)))))
                        if let invitation, invitation.question == request.id { host?.overlayConfirmInvitation(invitation.text) }
                    }
                }
            }
        } onCancel: {
            self.resolveConfirmation(id: requestID, registration: registration, approved: false)
        }
    }

    public func dismissConfirmation(id: Foundation.UUID) async {
        resolveConfirmation(id: id.uuidString, approved: false)
    }

    /// The Windows session became available or unavailable (lock / unlock,
    /// disconnect / reconnect). Becoming unavailable revokes every pending
    /// confirmation (see `revokePendingConfirmations`); becoming available
    /// again only re-admits new registrations — a revoked question is never
    /// revived, and the epoch bump refuses registrations begun while away.
    public func sessionAvailabilityChanged(_ available: Bool) {
        if available {
            lock.withLock {
                guard !sessionAvailable else { return }
                sessionAvailable = true
                confirmationEpoch &+= 1
            }
        } else {
            revokePendingConfirmations()
        }
    }

    /// Revokes every pending confirmation because the session is no longer
    /// available to answer it: each waiter resolves `false` (the coordinator
    /// fences that to `.cancelled`, never `.declined`, while inactive), the
    /// card is dismissed, and new registrations are refused until
    /// `sessionAvailabilityChanged(true)`. Idempotent; a late approve/decline
    /// for a revoked id finds nothing pending and is a no-op.
    public func revokePendingConfirmations() {
        let revoked: [(String, Pending)] = lock.withLock {
            sessionAvailable = false
            confirmationEpoch &+= 1
            let items = confirmations.map { ($0.key, $0.value) }
            confirmations.removeAll()
            presentedQuestion = nil
            currentHint = nil
            invitation = nil
            if !headless {
                for (id, _) in items { host?.overlayDismissConfirmation(requestID: id) }
            }
            return items
        }
        // Resume outside the lock, exactly once each: the entries are already
        // removed, so timeout/cancel/approve racing this cannot resume twice.
        for (_, pending) in revoked {
            pending.timeout.cancel()
            pending.continuation.resume(returning: false)
        }
    }

    public func showConfirmationHint(_ text: String) async {
        lock.withLock {
            guard !confirmations.isEmpty else { return }
            currentHint = text
            if !headless { host?.overlayConfirmHint(text) }
        }
    }

    public func inviteSpokenAnswer(_ text: String?, to question: Foundation.UUID) async {
        lock.withLock {
            guard sessionAvailable else { return }
            if let text {
                guard presentedQuestion == nil || presentedQuestion == question else { return }
                invitation = (question, text)
            } else if invitation?.question == question {
                invitation = nil
            }
            if presentedQuestion == question, !headless { host?.overlayConfirmInvitation(text) }
        }
    }

    /// The line currently under the question (hint takes precedence over invitation).
    var presentedHint: String? {
        lock.withLock {
            guard let question = presentedQuestion else { return nil }
            if let currentHint, !currentHint.isEmpty { return currentHint }
            return invitation?.question == question ? invitation?.text : nil
        }
    }

    public func showAnswer(_ text: String, isComplete: Bool) async {
        await showAnswer(text, isComplete: isComplete, admission: 0, generation: 0)
    }

    public func bindReplyTurn(admission: UInt64, generation: UInt64, policy: SessionProviderPolicy?) {
        lock.withLock {
            guard sessionAvailable, !headless else { return }
            host?.bindReplyTurn(admission: admission, generation: generation, policy: policy)
        }
    }

    public func showTurnState(state: AgentState, detail: String?, admission: UInt64, generation: UInt64) async {
        lock.withLock {
            guard sessionAvailable, confirmations.isEmpty, !headless else { return }
            host?.overlayTurnState(stateCode: Self.stateCode(for: state), detail: detail,
                                   admission: admission, generation: generation)
        }
    }

    public func showAnswer(_ text: String, isComplete: Bool, admission: UInt64, generation: UInt64) async {
        lock.withLock {
            guard sessionAvailable, confirmations.isEmpty, !headless else { return }
            host?.overlayAnswer(text, isComplete: isComplete, admission: admission, generation: generation)
        }
    }

    public func hide() async {
        lock.withLock {
            guard confirmations.isEmpty, !headless else { return }
            host?.overlayHide()
        }
    }

    // MARK: - Extras

    /// Live microphone level (0...1) for the pill's listening animation.
    public func setAudioLevel(_ level: Float) {
        host?.setAudioLevel(level)
    }

    /// True when the point is on our own overlay UI; used to filter
    /// `userActivityWithPoint` before it reaches the interrupt detector.
    public func isOwnPoint(_ point: Point) -> Bool {
        host?.isOwnPoint(x: point.x, y: point.y) ?? false
    }

    /// Resolves a pending `requestConfirmation`, exactly once. Called by the
    /// host action routing (`handleAction`) and directly by tests.
    public func resolveConfirmation(id: String, approved: Bool) {
        resolveConfirmation(id: id, registration: nil, approved: approved)
    }

    private func resolveConfirmation(id: String, registration: Foundation.UUID?, approved: Bool) {
        let pending: Pending? = lock.withLock {
            guard let item = confirmations[id],
                  registration == nil || registration == item.registration else { return nil }
            confirmations[id] = nil
            presentedQuestion = nil
            currentHint = nil
            invitation = nil
            if !headless { host?.overlayDismissConfirmation(requestID: id) }
            return item
        }
        guard let pending else { return }
        pending.timeout.cancel()
        pending.continuation.resume(returning: approved && Date() < pending.expiresAt)
    }

    /// Routes one `WindowsUIAction` arriving from `WindowsUIHost.onAction`.
    /// Confirmation actions resolve the pending card; the stop action reaches
    /// `onStop`. Everything else is left for the caller's own switch.
    public func handleAction(_ action: WindowsUIAction) {
        switch action {
        case let .confirmationResolved(requestID, approved):
            resolveConfirmation(id: requestID, approved: approved)
        case .stopRequested:
            onStop?()
        case let .sessionAvailabilityChanged(available):
            // Becoming unavailable revokes every pending confirmation and
            // refuses new registrations until the session is back; the
            // native action 16 fences first. A later denial (action 3)
            // names an already revoked request. No user decline is recorded.
            sessionAvailabilityChanged(available)
        default:
            break
        }
    }

    /// Number of confirmations still waiting for a resolution (tests/diagnostics).
    public var pendingConfirmationCount: Int {
        lock.withLock { confirmations.count }
    }

    // MARK: - Mapping helpers

    static func stateCode(for state: AgentState) -> Int {
        switch state {
        case .idle: return 0
        case .listening: return 1
        case .thinking: return 2
        case .acting: return 3
        case .awaitingConfirmation: return 4
        case .interrupted: return 6
        case .error: return 7
        }
    }

    static func riskLabel(_ risk: RiskLevel) -> String {
        switch risk {
        case .none: return "none"
        case .low: return "low"
        case .medium: return "medium"
        case .high: return "high"
        case .blocked: return "blocked"
        }
    }
}

/// The visible cursor that travels to each point before the real mouse acts,
/// drawn by the native pointer-guide window (`mode` 1=moving, 2=clicking,
/// 3=typing). Never receives input itself.
public final class WindowsPointerGuide: PointerGuide, @unchecked Sendable {
    private let lock = NSLock()
    private let host: WindowsUIHost?
    private let waitForFrame: @Sendable () async throws -> Void
    private var current: Point?
    private var movement = Foundation.UUID()
    private var markScope: VisualMarkScope?
    private var markFinished = false

    // Called only under lock. A stale trip/finish cannot invalidate Swift's
    // newer animation, even if its native commands would already be rejected.
    private func claim(_ scope: VisualMarkScope?) -> Bool {
        if let scope {
            guard scope.valid else { return false }
            if let prior = markScope {
                if prior == scope { return !markFinished }
                guard scope.isNewer(than: prior) else { return false }
            }
            markScope = scope; markFinished = false
            return true
        }
        return markScope == nil // unbound legacy CLI, never borrows a scoped gesture
    }

    public convenience init(host: WindowsUIHost? = nil) {
        self.init(host: host, waitForFrame: { try await Task.sleep(nanoseconds: 16_000_000) })
    }

    // Internal seam for a held/noncooperative frame wait in offline tests.
    init(host: WindowsUIHost?, waitForFrame: @escaping @Sendable () async throws -> Void) {
        self.host = host
        self.waitForFrame = waitForFrame
    }

    public func travel(to point: Point) async {
        _ = await travelLease(to: point)
    }

    private func travelLease(to point: Point) async -> Foundation.UUID? {
        guard !Task.isCancelled, point.x.isFinite, point.y.isFinite else { return nil }
        let scope = VisualMarkContext.current
        guard let (origin, lease) = lock.withLock({ () -> (Point, Foundation.UUID)? in
            guard !Task.isCancelled, claim(scope) else { return nil }
            movement = Foundation.UUID() // a newer movement/finish retires older animation frames
            return (current ?? point, movement)
        }) else { return nil }
        let distance = hypot(point.x - origin.x, point.y - origin.y)
        guard distance.isFinite else { return nil }
        let totalMilliseconds = Self.milliseconds(PointerTravel.duration(distance: min(distance, 10_000)))
        let steps = max(1, totalMilliseconds / 16)
        for step in 1...steps {
            let t = Double(step) / Double(steps)
            let sent = lock.withLock { () -> Bool in
                guard !Task.isCancelled, movement == lease, markScope == scope, !markFinished else { return false }
                host?.pointerUpdate(x: origin.x + (point.x - origin.x) * t,
                                    y: origin.y + (point.y - origin.y) * t, mode: 1)
                return true
            }
            guard sent else { return nil }
            do { try await waitForFrame() } catch { return nil }
            // Some fake/native waits can return normally even after cancellation.
            guard !Task.isCancelled else { return nil }
        }
        // The last update above already reached the destination. Never post a
        // duplicate final frame after a cancelled/superseded animation.
        return lock.withLock {
            guard !Task.isCancelled, movement == lease, markScope == scope, !markFinished else { return nil }
            current = point
            return lease
        }
    }

    public func click() async {
        lock.withLock {
            guard !Task.isCancelled, markScope == VisualMarkContext.current, !markFinished, let point = current else { return }
            host?.pointerUpdate(x: point.x, y: point.y, mode: 2)
        }
    }

    public func beginTyping(near point: Point?) async {
        guard !Task.isCancelled else { return }
        let lease: Foundation.UUID
        if let point {
            guard let arrived = await travelLease(to: point) else { return }
            lease = arrived
        } else {
            lease = lock.withLock { movement }
        }
        lock.withLock {
            guard !Task.isCancelled, movement == lease, markScope == VisualMarkContext.current,
                  !markFinished, let current else { return }
            host?.pointerUpdate(x: current.x, y: current.y, mode: 3)
        }
    }

    public func finish() async {
        // Finish belongs to its original step. A stale trail cannot clear a
        // newer movement or send that newer step a mode-zero command.
        lock.withLock {
            guard markScope == VisualMarkContext.current else { return }
            movement = UUID()
            host?.pointerUpdate(x: 0, y: 0, mode: 0)
            current = nil
            markFinished = markScope != nil
        }
    }

    private static func milliseconds(_ duration: Duration) -> Int {
        let components = duration.components
        return Int(components.seconds * 1_000 + components.attoseconds / 1_000_000_000_000_000)
    }
}
