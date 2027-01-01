import Foundation
import Testing
@testable import LumiereRuntime

@Suite("PrivacySettings")
struct PrivacySettingsTests {
    private func scratch() -> (UserDefaults, String) {
        let name = "PrivacySettingsTests.\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    @Test func theKeyIsTheOneTheSettingsScreenUses() {
        #expect(PrivacySettings.useBrowserHistoryKey == "Lumiere.privacy.browserHistoryExplicitOptIn.v1")
    }

    @Test func aMissingOrLegacyKeyDoesNotGrantConsent() {
        let (defaults, name) = scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(PrivacySettings.load(from: defaults).useBrowserHistory == false)
        defaults.set(true, forKey: "Lumiere.privacy.useBrowserHistory")
        materializeLinuxFixtureDefaults(defaults)
        #expect(!PrivacySettings.isUsingBrowserHistory(in: defaults))
        #expect(PrivacySettings().useBrowserHistory == false)
    }

    @Test func theChoiceIsSavedAndReadBack() {
        let (defaults, name) = scratch()
        defer { defaults.removePersistentDomain(forName: name) }
        PrivacySettings(useBrowserHistory: false).save(to: defaults)
        materializeLinuxFixtureDefaults(defaults)
        #expect(defaults.bool(forKey: PrivacySettings.useBrowserHistoryKey) == false)
        #expect(PrivacySettings.load(from: defaults).useBrowserHistory == false)
        #expect(PrivacySettings.isUsingBrowserHistory(in: defaults) == false)
        PrivacySettings(useBrowserHistory: true).save(to: defaults)
        materializeLinuxFixtureDefaults(defaults)
        #expect(PrivacySettings.isUsingBrowserHistory(in: defaults))
        // A value of the wrong kind falls back to the default.
        defaults.set("no", forKey: PrivacySettings.useBrowserHistoryKey)
        materializeLinuxFixtureDefaults(defaults)
        #expect(PrivacySettings.load(from: defaults).useBrowserHistory == false)
    }
}
