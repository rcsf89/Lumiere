import Foundation
import Testing
import VersaillesCore
@testable import VersaillesWindows

@Suite("Explicit classic CLI destinations")
struct WindowsVisionConnectionTests {
    private func noKey(_ name: String) -> String? {
        Issue.record("No key should have been read")
        return nil
    }

    @Test func missingDestinationOrModelNeverFallsBackToEnvironment() {
        #expect(throws: VersaillesError.self) {
            _ = try WindowsVisionConnection(endpoint: nil, model: "fixture", keyVariable: "FIXTURE", readKey: noKey)
        }
        #expect(throws: VersaillesError.self) {
            _ = try WindowsVisionConnection(endpoint: "https://example.invalid/v1", model: nil,
                                            keyVariable: "FIXTURE", readKey: noKey)
        }
    }

    @Test func localCanRunWithoutConsultingKeys() throws {
        let c = try WindowsVisionConnection(endpoint: "http://127.0.0.1:1234/v1", model: "fixture",
                                            keyVariable: nil, readKey: noKey)
        #expect(c.key == nil)
    }

    @Test func remoteRequiresExplicitCredentialAndSecureTransport() {
        #expect(throws: VersaillesError.self) {
            _ = try WindowsVisionConnection(endpoint: "https://example.invalid/v1", model: "fixture",
                                            keyVariable: nil, readKey: noKey)
        }
        #expect(throws: VersaillesError.self) {
            _ = try WindowsVisionConnection(endpoint: "http://example.invalid/v1", model: "fixture",
                                            keyVariable: "FIXTURE", readKey: noKey)
        }
    }

    @Test func onlyNamedKeyIsRead() throws {
        let c = try WindowsVisionConnection(endpoint: "https://example.invalid/v1", model: "fixture",
                                            keyVariable: "LUMIERE_FIXTURE") { name in
            #expect(name == "LUMIERE_FIXTURE")
            return "synthetic-only"
        }
        #expect(c.key?.reveal() == "synthetic-only")
    }
}
