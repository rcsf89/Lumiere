import Testing
@testable import LumiereRuntime
import LumiereCore

@Suite("Local application identity diagnostics")
struct DiagnosticApplicationIdentityTests {
    #if os(Windows)
    @Test(arguments: [
        #"D:\QA Fixtures\Private Project\editor.exe"#,
        #"%userprofile%\Private Workspace\private-editor.exe"#,
        #"\\fixture-server\Private Share\editor.exe"#,
        #"C:\tool.exe"#,
        "ordinary-secret-without-label",
        "",
    ])
    func executableIdentityNeverAppearsInWindowsDiagnostics(identity: String) {
        let app = AppRef(bundleID: identity, name: "private application name", pid: 1234)
        #expect(LoopDiagnostics.applicationLabel(app) == "pid-1234")
        #expect(app.bundleID == identity)
    }

    @Test func unknownProcessCannotFallBackToPrivateIdentityOrName() {
        let app = AppRef(bundleID: #"D:\Private Fixture\editor.exe"#, name: "private-name", pid: 0)
        #expect(LoopDiagnostics.applicationLabel(app) == "?")
        #expect(LoopDiagnostics.applicationLabel(AppRef(name: "private-name", pid: -1)) == "?")
        #expect(LoopDiagnostics.applicationLabel(AppRef(name: "private-name", pid: 1234)) == "pid-1234")
    }
    #else
    @Test func bundleIdentifierDiagnosticsUnchangedOnMac() {
        #expect(LoopDiagnostics.applicationLabel(AppRef(bundleID: "com.example.editor", name: "Editor", pid: 1234)) == "com.example.editor")
        #expect(LoopDiagnostics.applicationLabel(AppRef(name: "Editor", pid: 1234)) == "?")
    }
    #endif
}
