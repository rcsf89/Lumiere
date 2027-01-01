import Testing
import LumiereCore
@testable import LumiereWindows

// Only the visual admission prefix is the real method below. A counter after it
// records arrival at the original data path; no data store or writer is linked.
private final class SaveIngressProbe {
    struct Lock { func withLock<T>(_ body: () -> T) -> T { body() } }
    struct Gate { var active=true;func acceptsActivation(epoch: Int)->Bool { active && epoch==1 } }
    final class Tests {
        var hasTest=false, saving=false
        func beginSave()->Bool { guard !saving else { return false }; saving=true;hasTest=false;return true }
    }
    final class Host {
        struct Entry { let id: UInt64; let caption: String; let ok: Bool; let terminal: Bool }
        var receipts:[Entry]=[], microphoneFlags:[Bool]=[]
        func settingsSetSaveReceipt(requestID: UInt64,message: WindowsSettingsCaption,ok: Bool, terminal: Bool) {
            receipts.append(.init(id: requestID,caption: message.fallback,ok: ok,terminal: terminal))
        }
        func setMicrophoneCheckEligible(_ value: Bool) { microphoneFlags.append(value) }
    }
    let sessionLock=Lock(),settingsTests=Tests()
    var sessionAvailable=true,sessionGate=Gate(),uiHost:Host?=Host()
    var admittedCount=0, settingsDisplayLanguage: InterfaceLanguage = .english
    func activationEpoch(admission: Bool)->Int? { admission ? 1 : nil }
    func settingsText(_ source: String)->WindowsSettingsCaption { .reviewed(source: source,language: settingsDisplayLanguage) }
    func run(_ object: [String:Any],admission: Bool = true) {
        // GENERATED_SAVE_ADMISSION
        admittedCount += 1
        reportSave(message: settingsText("Definições guardadas."), ok: true)
        settingsTests.saving=false
    }
}

@Test func exactSaveIngressScopesInterimAndFinalToSameIDWithoutStartingTwice() {
    let p=SaveIngressProbe();p.settingsTests.hasTest=true
    p.run(["settingsSavePresentationID":"41"])
    let entries=p.uiHost!.receipts
    #expect(p.admittedCount==1 && entries.count==2)
    #expect(entries.map(\.id)==[41,41] && entries.map(\.terminal)==[false,true] && entries.map(\.ok)==[false,true])
    #expect(entries[1].caption=="Settings saved." && p.uiHost!.microphoneFlags==[false])
    p.settingsTests.saving=true
    p.run(["settingsSavePresentationID":"42"])
    #expect(p.admittedCount==1 && p.uiHost!.receipts.count==3)
    let busy=p.uiHost!.receipts[2]
    #expect(busy.id==42 && !busy.ok && busy.terminal && busy.caption==WindowsSettingsSavePresentation.busy(in:.english).fallback)
    #expect(p.uiHost!.microphoneFlags==[false])
}

@Test func exactSaveIngressWithoutAnIDDoesNotLoseAuthorizedSavesOrPaintAResult() {
    let p=SaveIngressProbe()
    p.run([:]);p.run(["settingsSavePresentationID":3]);p.run(["settingsSavePresentationID":"01"])
    #expect(p.admittedCount==3 && p.uiHost!.receipts.isEmpty && p.uiHost!.microphoneFlags==[false,false,false])
}

@Test func aCanonicalTicketCannotAdmitASaveWhenLiveSessionOrEpochRefusesIt() {
    let p=SaveIngressProbe(),form:[String:Any]=["settingsSavePresentationID":"400"]
    p.run(form,admission:false);p.sessionAvailable=false;p.run(form);p.sessionAvailable=true;p.sessionGate.active=false;p.run(form)
    #expect(p.admittedCount==0 && p.uiHost!.receipts.isEmpty && p.uiHost!.microphoneFlags.isEmpty)
}
