import Foundation
import Testing
@testable import LumiereWindows

/// Metadata-only fixtures, no COM enumeration, audio, microphone or network.
@Suite("Portugal voice selection: exact ID, no silent fallback")
struct WindowsSapiPortugalPreferenceTests {
    private let helia = WindowsSapiPortugalVoice(id: "fixture-H", name: "Voz H")
    private let other = WindowsSapiPortugalVoice(id: "fixture-O", name: "Voz O")

    @Test func absentAutomaticAndUnavailableAreDifferent() {
        let key = WindowsSapiPortugalPreference.key
        var values: [String: Any] = ["Fixture.OtherInstallation.sapiPortugalVoiceID": "old"]
        func selectedID() -> String? { WindowsSapiPortugalPreference.storedID { values[$0] } }
        #expect(selectedID() == nil)
        values[key] = ""
        #expect(selectedID() == "")
        values[key] = helia.id
        #expect(selectedID() == helia.id)
        #expect(WindowsSapiPortugalPreference.accepts(helia.id, previous: helia.id, installed: [other]))
        #expect(!WindowsSapiPortugalPreference.accepts("unknown", previous: helia.id, installed: [other]))
        values[key] = 42
        #expect(selectedID()?.isEmpty == false)
    }

    @Test func localChoiceIsNotAFallbackAndDoesNotReviveRemote() {
        #expect(WindowsSapiPortugalPreference.useSapi(locale: "pt-PT", localOnly: true,
            hasExplicitRemote: true, storedLocalID: nil))
        #expect(WindowsSapiPortugalPreference.useSapi(locale: "pt-PT", localOnly: false,
            hasExplicitRemote: false, storedLocalID: nil))
        #expect(!WindowsSapiPortugalPreference.useSapi(locale: "pt-PT", localOnly: false,
            hasExplicitRemote: true, storedLocalID: nil))
        for selection in ["", "removed", helia.id] {
            #expect(WindowsSapiPortugalPreference.useSapi(locale: "pt-PT", localOnly: false,
                hasExplicitRemote: true, storedLocalID: selection))
            #expect(!WindowsSapiPortugalPreference.useSapi(locale: "en-US", localOnly: false,
                hasExplicitRemote: true, storedLocalID: selection))
        }
    }

    @Test func metadataAndWireIDsMustBeExact() {
        let entries = WindowsSapiPortugalVoices.displayEntries([
            other, helia, helia, .init(id: "bad\u{0}", name: "Invalid"),
            .init(id: "bad-name", name: "Voice\u{1}"),
        ])
        #expect(entries == [helia, other])
        #expect(WindowsSapiPortugalPreference.accepts(helia.id, previous: nil, installed: entries))
        #expect(!WindowsSapiPortugalPreference.accepts("FIXTURE-H", previous: nil, installed: entries))
        let verified = WindowsSapiPortugalVoice(id: "é", name: "Voz")
        let visuallySame = "e\u{301}"
        #expect(!WindowsSapiPortugalPreference.accepts(visuallySame, previous: nil, installed: [verified]))
        #expect(WindowsSapiPortugalPreference.isPortugal("PT_pt"))
        #expect(!WindowsSapiPortugalPreference.isPortugal("pt-BR"))
    }
}
