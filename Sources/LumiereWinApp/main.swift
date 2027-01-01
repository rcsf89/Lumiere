// LumiereWinApp - native Windows desktop shell for Lumiere.
//
// Runs the Win32 UI engine (status pill, tray, hotkey, invocation bar,
// settings window) plus the full session pipeline from
// `WindowsSessionAssembly`. A second launch exits quietly via the
// single-instance mutex.
import CWinNative
import Dispatch
import Foundation
import WinSDK
import LumiereCore
import LumierePlatform
import LumiereProviders
import LumiereRuntime
import LumiereWindows

if let result = PackageStartupProbe.runIfRequested(CommandLine.arguments) {
    exit(result)
}

enablePerMonitorV2DPIAwareness()

// Single instance: the mutex stays alive for the process lifetime, so a
// second launch sees ERROR_ALREADY_EXISTS and exits.
var mutexName = [WCHAR]("Local\\LumiereWinAppSingleInstance".utf16)
mutexName.append(0)
let singleInstanceMutex = mutexName.withUnsafeBufferPointer { buffer in
    CreateMutexW(nil, false, buffer.baseAddress)
}
_ = singleInstanceMutex
if GetLastError() == ERROR_ALREADY_EXISTS {
    exit(0)
}

/// Construct all real ports only in response to an explicit real invocation or settings action.
private struct DesktopSession: Sendable {
    let assembly: WindowsSessionAssembly
    let meter: Task<Void, Never>
}

/// Synchronous mirror of the assembly the lazy slot has already created,
/// so a Windows-session lock/unlock can fence it on the native callback
/// itself. Reading it never creates an assembly; it stays nil until an
/// explicit real operation builds one.
private final class ExistingAssembly: @unchecked Sendable {
    private let lock = NSLock()
    private var assembly: WindowsSessionAssembly?
    private var available = false // unknown is unavailable
    /// Bumped when the session becomes unavailable. Work admitted before a
    /// lock carries the old epoch and must not execute after a later unlock
    /// merely because availability is true again; stop is exempt.
    private var epoch: UInt64 = 0

    func stopRevokedReply() {
        let existing = lock.withLock { assembly }
        existing?.stopRevokedReply()
    }

    func remember(_ assembly: WindowsSessionAssembly) {
        // Serialize the initial fence with every later WTS transition; do
        // not replay a sampled false after a newer unlock (or vice versa).
        lock.withLock {
            self.assembly = assembly
            if !available { assembly.sessionBecameUnavailable() }
        }
    }

    var currentEpoch: UInt64 { lock.withLock { epoch } }

    func acceptsActivation(epoch expected: UInt64) -> Bool {
        lock.withLock { available && epoch == expected }
    }

    func routeSessionAvailability(_ value: Bool) {
        lock.withLock {
            guard value != available else { return }
            available = value
            if value {
                assembly?.sessionBecameAvailable() // re-admit only; no activation
            } else {
                epoch &+= 1
                assembly?.sessionBecameUnavailable()
            }
        }
    }
}

private final class DesktopShell: Sendable {
    private let host: WindowsUIHost
    private let admission: WindowsTrainingAdmission
    private let existingAssembly: ExistingAssembly
    private let realSession: WindowsLazySessionSlot<DesktopSession>

    init(host: WindowsUIHost) {
        self.host = host
        let admission = WindowsTrainingAdmission()
        admission.setSessionAvailable(false) // unknown until the native WTS callback
        self.admission = admission
        let mirror = ExistingAssembly()
        self.existingAssembly = mirror
        self.realSession = WindowsLazySessionSlot {
            let assembly = WindowsSessionAssembly(uiHost: host, includeConsoleHostsAsOwn: false)
            mirror.remember(assembly)
            let meter = Task {
                for await level in assembly.microphone.level {
                    if Task.isCancelled { break }
                    host.setAudioLevel(level)
                }
            }
            return DesktopSession(assembly: assembly, meter: meter)
        }
    }

    /// Reserve synchronously on the native UI callback, not after launching the Task.
    private func runReal(_ operation: WindowsTrainingAdmission.RealOperation, create: Bool,
                         onRejection: (@Sendable () -> Void)? = nil,
                         work: @escaping @Sendable (WindowsSessionAssembly?, WindowsExplicitActivationTicket) async -> Bool) {
        let epoch = existingAssembly.currentEpoch
        guard let ticket = admission.beginReal(operation) else { onRejection?(); return }
        // The native callback has a temporary microphone fence. Retain a
        // balanced lease before it returns, through every asynchronous exit.
        host.microphoneCheckAction(true)
        // Capture at native admission, not when the asynchronous work starts.
        // The assembly verifies this outside its locks, then keeps its own
        // availability epoch across every await of the explicit activation.
        let activation = WindowsExplicitActivationTicket(epoch: epoch) { [mirror = existingAssembly, gate = admission] expected in
            gate.acceptsRealWork(ticket) && mirror.acceptsActivation(epoch: expected)
        }
        Task { [slot = realSession, gate = admission, host = self.host] in
            defer { host.microphoneCheckAction(false) }
            // Admitted before a lock fence but not yet run: do not create
            // the assembly or start work while the session is unavailable,
            // nor after a later unlock (epoch moved): that invocation was
            // made before the lock and needs a fresh explicit one. Stop
            // always proceeds, and never creates.
            // New text/voice requests admitted after Stop wait for every
            // earlier interrupt before they can create or use a session.
            // Stop/settings/confirmation are never parked here.
            guard await gate.waitForEarlierStops(ticket),
                  operation == .stop || (!Task.isCancelled && activation.isCurrent) else {
                gate.finishReal(ticket)
                onRejection?()
                return
            }
            let session: DesktopSession?
            if create {
                session = await slot.obtainForRealWork(admission: activation)
            } else {
                session = await slot.existing()
            }
            guard operation == .stop || (!Task.isCancelled && activation.isCurrent) else {
                gate.finishReal(ticket)
                onRejection?()
                return
            }
            let voiceStopped = await work(session?.assembly, activation)
            gate.finishReal(ticket, voiceStopped: voiceStopped)
        }
    }

    private func shutdown() async {
        if let current = await realSession.close() {
            current.meter.cancel()
            await current.assembly.stop()
        }
        host.stop()
        exit(0)
    }

    /// Local latency UI. Like training, never constructs the lazy receiver.
    private func showLatency(_ command: WindowsLatencyCommand, ticket: UInt64) {
        guard ticket != 0 else { return }
        let language = InterfaceLanguage.current()
        switch admission.beginLocalTextCheck() {
        case .busy, .alreadyPending:
            host.overlayAnswer(command.message(.unavailable, language: language), isComplete: true, admission: ticket, generation: 0)
        case .check(let check):
            Task { [slot = realSession, gate = admission, host = self.host] in
                let result: SessionLatencyControlResult
                if case let .control(control) = command, let existing = await slot.existing() {
                    result = await existing.assembly.applyLatencyControl(control,
                        admission: gate.latencyAuthorization(check: check, nativeControl: {
                            host.controlNativeReplyLatency(control, admission: ticket)
                        }))
                } else {
                    result = .unavailable
                }
                let native: WindowsCompositorLatency?
                if case .report = result { native = host.nativeReplyLatency(admission: ticket) }
                else { native = nil }
                let panel = command.message(result, language: language, native: native, includeNative: true)
                let busy = command.message(.unavailable, language: language)
                gate.finishTrainingCheck(check, sessionIdle: result != .unavailable || command == .invalid) { style in
                    guard !Task.isCancelled else { return }
                    host.overlayAnswer(style == .preview ? panel : busy, isComplete: true, admission: ticket, generation: 0)
                }
            }
        case .unavailable, .closed:
            break
        }
    }

    /// Written local preview: use the same non-constructing idle check as training, but paint
    /// only a read-only reply under the exact native text ticket. There is no approval callback.
    private func showTypedPlan(_ plan: WindowsTypedPlanPreview, ticket: UInt64) {
        plan.presentIfIdle(ticket: ticket, gate: admission, language: .current(), existingIsIdle: { [slot = realSession] in
            guard let existing = await slot.existing() else { return true }
            return await existing.assembly.canPresentTraining()
        }, display: { [host] panel, id in
            // Local presentation owns this admission but never binds a managed-turn generation.
            host.overlayAnswer(panel, isComplete: true, admission: id, generation: 0)
        })
    }

    private func showTraining(requestID: UInt64, scenario: TrainingScenario) {
        switch admission.beginTrainingCheck() {
        case .busy:
            host.showTraining(requestID: requestID, text: WindowsTrainingPresentation.busy, isPreview: false)
        case .check(let check):
            Task { [slot = realSession, gate = admission, host = self.host] in
                // Merely reading an existing coordinator's readiness must never build
                // an assembly, read configuration, open a microphone or inspect its history.
                let sessionIdle: Bool
                if let current = await slot.existing() {
                    sessionIdle = await current.assembly.canPresentTraining()
                } else {
                    sessionIdle = true
                }
                let preview = sessionIdle ? WindowsTrainingPresentation.exampleText(scenario: scenario) : WindowsTrainingPresentation.busy
                // If a real callback arrived during the state check, the ticket has
                // been superseded. No stale simulation or error replaces a real pill.
                gate.finishTrainingCheck(check, sessionIdle: sessionIdle) { presentation in
                    host.showTraining(requestID: requestID,
                                      text: presentation == .preview ? preview : WindowsTrainingPresentation.busy,
                                      isPreview: presentation == .preview)
                }
            }
        case .alreadyPending:
            host.showTraining(requestID: requestID, text: WindowsTrainingPresentation.busy, isPreview: false)
        case .closed, .unavailable:
            // Nothing is presented while the Windows session is unavailable,
            // and unlocking does not present it later either.
            break
        }
    }

    /// Local shell preference only: no provider, microphone, input injection
    /// or real coordinator is constructed merely to restore a keyboard shortcut.
    private func applyInvocationShortcut(_ preset: String, persist: Bool) {
        let chord: (modifiers: UInt32, key: UInt32)
        switch preset {
        // Retired values still reach the native host so it can report a saved
        // but inactive preference without silently rewriting it.
        case "6,122": chord = (6, 122) // Retired F11. Never take over an editing shortcut without opt-in.
        case "3,32": chord = (3, 32)  // Ctrl+Alt+Space
        case "6,32": chord = (6, 32)  // Ctrl+Shift+Space
        case "3,76": chord = (3, 76)  // Ctrl+Alt+L
        case "0,0":  chord = (0, 0)   // Tray remains available
        default: return
        }
        guard host.setHotkey(modifiers: chord.modifiers, vk: chord.key) else { return }
        if persist {
            UserDefaults.standard.set(preset, forKey: WindowsSessionAssembly.hotkeyDefaultsKey)
        }
    }

    func restoreInvocationShortcut() {
        guard let saved = UserDefaults.standard.string(forKey: WindowsSessionAssembly.hotkeyDefaultsKey) else { return }
        applyInvocationShortcut(saved, persist: false)
    }

    func handle(_ action: WindowsUIAction) {
        // Native admission has already changed before this callback. Signal
        // only a revoked reply's output slot, not microphone/confirmation/work.
        switch action {
        case .invocationTextSubmitted, .admittedVoiceToggle, .replyOnlyVoiceToggle,
             .invocationVoiceToggle, .stopRequested, .openSettings, .invocationCancelled, .quitRequested,
             .sessionAvailabilityChanged(false):
            existingAssembly.stopRevokedReply()
        case .settingsSaved(let json):
            if WindowsSessionAssembly.interfaceLanguageRequestID(in: json) == nil {
                existingAssembly.stopRevokedReply()
            }
        default: break
        }
        switch action {
        case .chooseReplyOutput(let textOnly):
            host.selectReplyOutput(textOnly: textOnly, stopRevoked: existingAssembly.stopRevokedReply)
        case .changeInvocationShortcut(let preset):
            applyInvocationShortcut(preset, persist: true)
        case .hotkeyPressed:
            host.showInvocation(focusVoice: false)
        case .invocationTextSubmitted(let text, let objectiveAdmission):
            // Local diagnostic commands are consumed even when malformed or unavailable.
            if let command = WindowsLatencyCommand.parse(text) {
                showLatency(command, ticket: objectiveAdmission)
                return
            }
            // Consume valid *and* invalid previews before constructing the real session.
            if let plan = WindowsTypedPlanPreview.parse(text) {
                showTypedPlan(plan, ticket: objectiveAdmission)
                return
            }
            runReal(.task, create: true) { assembly, activation in
                await assembly?.submitText(text, admission: activation, objectiveAdmission: objectiveAdmission)
                return false
            }
        case .vetoScroll(let ticket, let turn, let up):
            let slot = realSession
            Task {
                // A veto can never activate a coordinator, open a microphone or be dictated to a model.
                guard let existing = await slot.existing() else { return }
                await existing.assembly.vetoContinuousScroll(admission: ticket, turn: turn, up: up)
            }
        case .admittedVoiceToggle(let ticket):
            runReal(.voice, create: true) { assembly, activation in
                await assembly?.toggleListening(admission: activation, objectiveAdmission: ticket)
                return false
            }
        case .replyOnlyVoiceToggle(let readingTicket):
            runReal(.voice, create: true) { assembly, activation in
                await assembly?.toggleListening(admission: activation, replyAdmission: readingTicket)
                return false
            }
        case .invocationVoiceToggle:
            runReal(.voice, create: true) { assembly, activation in
                await assembly?.toggleListening(admission: activation)
                return false
            }
        case .stopRequested:
            // Never start a session as a consequence of a stop or a training request.
            runReal(.stop, create: false) { assembly, _ in
                await assembly?.interrupt()
                if let assembly { return !(await assembly.hasOpenVoiceRequest()) }
                return true
            }
        case .openSettings(let requestID, let onboarding):
            runReal(.settings, create: true) { [host = self.host] assembly, activation in
                guard activation.isCurrent else { return false }
                if let assembly {
                    let stateJSON = await assembly.settingsStateJSON()
                    guard activation.isCurrent else { return false }
                    host.showSettings(initialStateJSON: stateJSON, onboarding: onboarding, requestID: requestID)
                }
                return false
            }
        case .settingsSaved(let json):
            let languageID = WindowsSessionAssembly.interfaceLanguageRequestID(in: json)
            if let languageID, !host.noteInterfaceLanguageRequest(languageID) { return }
            let reconcile: @Sendable () -> Void = { [host = self.host] in
                if let languageID {
                    host.reconcileInterfaceLanguage(requestID: languageID)
                }
            }
            // Settings had to be opened first; a locale receipt must never create a new assembly.
            runReal(.settings, create: languageID == nil, onRejection: reconcile) { assembly, activation in
                guard activation.isCurrent, let assembly else { reconcile(); return false }
                await assembly.applySettings(json: json, admission: activation)
                return false
            }
        case .settingsListGoModels(let json):
            runReal(.settings, create: true) { assembly, activation in
                guard activation.isCurrent else { return false }
                await assembly?.listGoModels(json: json, admission: activation)
                return false
            }
        case .settingsTestConnection(let json, let requestID):
            runReal(.settings, create: true) { assembly, activation in
                guard activation.isCurrent else { return false }
                await assembly?.testConnection(json: json, admission: activation, settingsRequestID: requestID)
                return false
            }
        case .confirmationResolved:
            runReal(.confirmation, create: false) { assembly, activation in
                guard activation.isCurrent else { return false }
                assembly?.uiOverlay?.handleAction(action)
                return false
            }
        case .quitRequested:
            admission.close()
            Task { await self.shutdown() }
        case .trainingRequested(let requestID, let scenario):
            showTraining(requestID: requestID, scenario: scenario)
        case .sessionAvailabilityChanged(let available):
            // Synchronous mirror only: update the admission gate and fence
            // (or un-gate) the assembly that already exists. Lock/unlock
            // never creates an assembly, starts work or presents anything.
            // Close admission before fencing; reopen only after the assembly
            // gate reflects the unlock. Neither route constructs a session.
            if !available { admission.setSessionAvailable(false) }
            existingAssembly.routeSessionAvailability(available)
            if available { admission.setSessionAvailable(true) }
        case .invocationCancelled:
            break
        }
    }
}

let host = WindowsUIHost(enableShell: true)
private let shell = DesktopShell(host: host)
shell.restoreInvocationShortcut()
host.onAction = { [shell] action in shell.handle(action) }

// Setup is now opened explicitly through the tray. In particular a fresh install
// can show its offline training exercise without first creating any real ports.

// The native UI thread owns its own message loop; park the main thread so
// the process (and the cooperative pool running the Tasks above) stays up.
dispatchMain()
