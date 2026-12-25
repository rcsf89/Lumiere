import Foundation
import Testing
import LumiereCore
import LumierePlatform
@testable import LumiereWindows

@Suite("Windows minimize shortcut")
struct WindowsMinimizeShortcutTests {
    private let frame = Rect(x: 10, y: 20, width: 800, height: 600)
    private var evidence: ActionWindowEvidence {
        ActionWindowEvidence(
            identity: WindowCaptureIdentity(pid: 42, token: 101, frame: frame),
            rootElement: nil
        )
    }

    @Test("only Cmd+M and Cmd+H put the window away; Ctrl+M/H stay in-app commands")
    func putsAway() throws {
        for key in ["m", "h"] {
            #expect(WindowsInputDriver.putsAway(try KeyCombo(key: key, modifiers: [.command])))
            #expect(!WindowsInputDriver.putsAway(try KeyCombo(key: key, modifiers: [.control])))
            #expect(!WindowsInputDriver.putsAway(try KeyCombo(key: key, modifiers: [.command, .shift])))
        }
        #expect(!WindowsInputDriver.putsAway(try KeyCombo(key: "n", modifiers: [.command])))
    }

    @Test("canonical start/end chords are typed as Ctrl+Home and Ctrl+End")
    func startAndEndChords() throws {
        #expect(try WindowsInputDriver.virtualKey(for: "home") == (0x24, true))
        #expect(try WindowsInputDriver.virtualKey(for: "end") == (0x23, true))
        let home = WindowsInputDriver.windowsChord(for: try KeyCombo(key: "up", modifiers: [.command]))
        #expect(home.key == "home")
        #expect(home.modifiers == [.control])
        let end = WindowsInputDriver.windowsChord(for: try KeyCombo(key: "down", modifiers: [.command]))
        #expect(end.key == "end")
        #expect(end.modifiers == [.control])
    }

    @Test("minimize requires the exact verified foreground window")
    func authorizedWindowOnly() {
        #expect(WindowsInputDriver.canMinimize(
            evidence: evidence, foregroundPid: 42, foregroundToken: 101,
            foregroundFrame: frame, foregroundClass: "Notepad"
        ))
        // No evidence: never minimize whatever is in front.
        #expect(!WindowsInputDriver.canMinimize(
            evidence: nil, foregroundPid: 42, foregroundToken: 101,
            foregroundFrame: frame, foregroundClass: "Notepad"
        ))
        // Another process, another window of the same process, or a moved window: refuse.
        #expect(!WindowsInputDriver.canMinimize(
            evidence: evidence, foregroundPid: 43, foregroundToken: 101,
            foregroundFrame: frame, foregroundClass: "Notepad"
        ))
        #expect(!WindowsInputDriver.canMinimize(
            evidence: evidence, foregroundPid: 42, foregroundToken: 102,
            foregroundFrame: frame, foregroundClass: "Notepad"
        ))
        #expect(!WindowsInputDriver.canMinimize(
            evidence: evidence, foregroundPid: 42, foregroundToken: 101,
            foregroundFrame: Rect(x: 11, y: 20, width: 800, height: 600), foregroundClass: "Notepad"
        ))
        // The agent's own window is never a target, even with matching evidence.
        #expect(!WindowsInputDriver.canMinimize(
            evidence: evidence, foregroundPid: 42, foregroundToken: 101,
            foregroundFrame: frame, foregroundClass: "Notepad", ownPid: 42
        ))
        // Desktop/taskbar are never targets, even with matching evidence.
        for shellClass in ["Progman", "WorkerW", "Shell_TrayWnd", "Shell_SecondaryTrayWnd", ""] {
            #expect(!WindowsInputDriver.canMinimize(
                evidence: evidence, foregroundPid: 42, foregroundToken: 101,
                foregroundFrame: frame, foregroundClass: shellClass
            ))
        }
    }
}
