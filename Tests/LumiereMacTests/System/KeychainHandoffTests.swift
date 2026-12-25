import Foundation
import Testing
@testable import LumiereMac

/// The install-time hand-off is exercised end to end with two differently signed binaries. These tests cover the parts that need no second binary.
@Suite("Keychain hand-off")
struct KeychainHandoffTests {
    @Test func normalLaunchesAreNotHandOffs() {
        #expect(KeychainHandoff.runIfRequested(arguments: ["/Applications/Lumiere.app/Contents/MacOS/Lumiere"]) == nil)
        #expect(KeychainHandoff.runIfRequested(arguments: ["Lumiere", "--agent-test-output", "x"]) == nil)
    }

    @Test func onlyTheAppServiceAndTestServicesCanBeHandedOff() {
        #expect(KeychainHandoff.isAllowedService("dev.lumiere.secrets"))
        #expect(KeychainHandoff.isAllowedService("dev.lumiere.tests.0F1E"))
        #expect(!KeychainHandoff.isAllowedService("dev.lumiere.tests."))
        #expect(!KeychainHandoff.isAllowedService("com.example.other"))
        #expect(KeychainHandoff.runIfRequested(arguments: ["V", "--keychain-handoff-export", "--service", "com.example.other"])
            == KeychainHandoff.ExitCode.usage.rawValue)
        #expect(KeychainHandoff.runIfRequested(arguments: ["V", "--keychain-handoff-import"])
            == KeychainHandoff.ExitCode.usage.rawValue)
    }

    @Test func theInstalledBuildDeletesOnlyCopiesTheNewBuildCannotRead() {
        let exported = [
            KeychainHandoff.Payload.Item(ref: "provider.jev.apiKey", account: "provider.jev.apiKey", value: "fake-1"),
            KeychainHandoff.Payload.Item(ref: "provider.gemini.apiKey", account: "provider.gemini.apiKey#abc", value: "fake-2"),
        ]
        // Reinstalling the same build: the new build reads the same copy, so nothing is deleted.
        #expect(KeychainHandoff.accountsToDelete(exported: exported) { _ in true }.isEmpty)
        #expect(KeychainHandoff.accountsToDelete(exported: exported) { _ in false }
            == ["provider.jev.apiKey", "provider.gemini.apiKey#abc"])
    }

    @Test func importRefusesAnInstalledBuildWithoutTheHandOff() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("keychain-handoff-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let old = directory.appendingPathComponent("Lumiere")
        try Data("not a build that knows the hand-off".utf8).write(to: old)

        #expect(KeychainHandoff.importKeys(from: old.path, service: "dev.lumiere.tests.\(UUID().uuidString)")
            == .notSupportedByInstalledBuild)
    }

    @Test func payloadRoundTripsAndCarriesTheMarker() throws {
        let payload = KeychainHandoff.Payload(marker: KeychainHandoff.marker, items: [
            .init(ref: "provider.jev.apiKey", account: "provider.jev.apiKey#0a", value: "fake-value"),
        ])
        let decoded = try JSONDecoder().decode(KeychainHandoff.Payload.self, from: JSONEncoder().encode(payload))
        #expect(decoded == payload)
    }
}
