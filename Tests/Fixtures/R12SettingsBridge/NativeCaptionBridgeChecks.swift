import Testing
import LumiereCore
import CWinNativeCaptionFixture
@testable import LumiereWindows

@Test func exactSwiftABIBridgePreservesFallbackAndDoesNotMutateSelectors() {
    let host = CaptionFixtureHost()
    let h = host.handle
    let known = WindowsSettingsCaption.reviewed(source: "Definições guardadas.", language: .spanish)
    host.settingsSetConnectionReceipt(requestID: 0, message: known, ok: true)
    #expect(fixture_calls(h) == 0)
    host.settingsSetConnectionReceipt(requestID: 42, message: known, ok: true)
    #expect(fixture_calls(h) == 1 && fixture_kind(h) == 1 && fixture_request(h) == 42 && fixture_ok(h) == 1)
    for (i, language) in InterfaceLanguage.allCases.enumerated() {
        #expect(String(cString: fixture_shown(h, Int32(i))) == InterfaceText.localized("Definições guardadas.", language: language))
    }
    host.settingsSetTestResult(message: .opaque("Definições guardadas."), ok: false)
    #expect(fixture_calls(h) == 2 && fixture_kind(h) == 2 && fixture_ok(h) == 0)
    for i in 0..<7 { #expect(String(cString: fixture_shown(h, Int32(i))) == "Definições guardadas.") }
    host.settingsSetGoModels(requestID: "123", idsJSON: #"["MODEL-ID"]"#, message: known)
    #expect(fixture_calls(h) == 3 && fixture_kind(h) == 3)
    #expect(String(cString: fixture_go(h)) == "123" && String(cString: fixture_ids(h)) == #"["MODEL-ID"]"#)
    let ja = InterfaceText.localized("Definições guardadas.", language: .japanese)
    #expect(String(cString: fixture_shown(h, 5)) == ja)
}

@Test func saveStatusBridgePreservesOnlyExplicitTicketAndTerminalFlag() {
    let host=CaptionFixtureHost()
    let h=host.handle
    let busy=WindowsSettingsSavePresentation.busy(in: .japanese)
    host.settingsSetSaveReceipt(requestID: 0, message: busy, ok: true, terminal: true)
    #expect(fixture_calls(h)==0)
    host.settingsSetSaveReceipt(requestID: UInt64.max, message: busy, ok: false, terminal: false)
    #expect(fixture_calls(h)==1 && fixture_kind(h)==4 && fixture_request(h)==UInt64.max)
    #expect(fixture_terminal(h)==0 && fixture_ok(h)==0)
    let ja="前の変更を保存中です。新たな保存は開始していません。"
    #expect(String(cString: fixture_shown(h, 5))==ja)
    host.settingsSetSaveReceipt(requestID: 15, message: .opaque("fake result"), ok: true, terminal: true)
    #expect(fixture_calls(h)==2 && fixture_kind(h)==4 && fixture_request(h)==15)
    #expect(fixture_terminal(h)==1 && fixture_ok(h)==1)
    for i in 0..<7 { #expect(String(cString: fixture_shown(h, Int32(i)))=="fake result") }
}
