// VersaillesWinApp - native Windows desktop shell for Versailles.
//
// Runs the Win32 UI engine (status pill, tray, hotkey, invocation bar,
// settings window) plus the full session pipeline from
// `WindowsSessionAssembly`. A second launch exits quietly via the
// single-instance mutex.
import CWinNative
import Dispatch
import Foundation
import WinSDK
import VersaillesCore
import VersaillesPlatform
import VersaillesProviders
import VersaillesRuntime
import VersaillesWindows

enablePerMonitorV2DPIAwareness()

// Single instance: the mutex stays alive for the process lifetime, so a
// second launch sees ERROR_ALREADY_EXISTS and exits.
var mutexName = [WCHAR]("Local\\VersaillesWinAppSingleInstance".utf16)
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

private final class DesktopShell: Sendable {
    private let host: WindowsUIHost
    private let admission = WindowsTrainingAdmission()
    private let realSession: WindowsLazySessionSlot<DesktopSession>

    init(host: WindowsUIHost) {
        self.host = host
        self.realSession = WindowsLazySessionSlot {
            let assembly = WindowsSessionAssembly(uiHost: host, includeConsoleHostsAsOwn: false)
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
                         work: @escaping @Sendable (WindowsSessionAssembly?) async -> Bool) {
        guard let ticket = admission.beginReal(operation) else { return }
        Task { [slot = realSession, gate = admission] in
            let session: DesktopSession?
            if create {
                session = await slot.obtainForRealWork()
            } else {
                session = await slot.existing()
            }
            let voiceStopped = await work(session?.assembly)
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
        case .closed:
            break
        }
    }

    /// Local shell preference only: no provider, microphone, input injection
    /// or real coordinator is constructed merely to restore a keyboard shortcut.
    private func applyInvocationShortcut(_ preset: String, persist: Bool) {
        let chord: (modifiers: UInt32, key: UInt32)
        switch preset {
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
        switch action {
        case .changeInvocationShortcut(let preset):
            applyInvocationShortcut(preset, persist: true)
        case .hotkeyPressed:
            host.showInvocation(focusVoice: false)
        case .invocationTextSubmitted(let text):
            runReal(.task, create: true) { assembly in
                await assembly?.submitText(text)
                return false
            }
        case .invocationVoiceToggle:
            runReal(.voice, create: true) { assembly in
                await assembly?.toggleListening()
                return false
            }
        case .stopRequested:
            // Never start a session as a consequence of a stop or a training request.
            runReal(.stop, create: false) { assembly in
                await assembly?.interrupt()
                if let assembly { return !(await assembly.hasOpenVoiceRequest()) }
                return true
            }
        case .openSettings, .openOnboarding:
            let onboarding = action == .openOnboarding
            runReal(.settings, create: true) { [host = self.host] assembly in
                if let assembly {
                    let stateJSON = await assembly.settingsStateJSON()
                    host.showSettings(initialStateJSON: stateJSON, onboarding: onboarding)
                }
                return false
            }
        case .settingsSaved(let json):
            runReal(.settings, create: true) { assembly in
                await assembly?.applySettings(json: json)
                return false
            }
        case .settingsListGoModels(let json):
            runReal(.settings, create: true) { assembly in
                await assembly?.listGoModels(json: json)
                return false
            }
        case .settingsTestConnection(let json):
            runReal(.settings, create: true) { assembly in
                await assembly?.testConnection(json: json)
                return false
            }
        case .confirmationResolved:
            runReal(.confirmation, create: false) { assembly in
                assembly?.uiOverlay?.handleAction(action)
                return false
            }
        case .quitRequested:
            admission.close()
            Task { await self.shutdown() }
        case .trainingRequested(let requestID, let scenario):
            showTraining(requestID: requestID, scenario: scenario)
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
