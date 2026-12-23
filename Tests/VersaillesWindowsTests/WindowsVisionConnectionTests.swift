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
        #expect(c.isLoopback)
        #expect(try c.makeGenerator().configuration.lockModel)
    }

    @Test func localhostIsNumericAndNeverConsultsCredentials() throws {
        for url in ["http://localhost:1234/v1", "http://localhost.:1234/v1"] {
            let c = try WindowsVisionConnection(endpoint: url, model: "fixture", keyVariable: nil, readKey: noKey)
            #expect(c.endpoint.host == "127.0.0.1")
            #expect(c.isLoopback)
            #expect(c.key == nil)
        }
        for endpoint in ["http://localhost:1234/v1", "https://127.0.0.1:1234/v1", "http://[::1]:1234/v1"] {
            #expect(throws: VersaillesError.self) {
                _ = try WindowsVisionConnection(endpoint: endpoint, model: "fixture", keyVariable: "FIXTURE", readKey: noKey)
            }
        }
    }

    @Test func ambiguousLocalAddressesCannotTurnIntoCredentialedRemoteModels() {
        for endpoint in ["https://service.localhost/v1", "https://127.0.0.2/v1",
                         "https://127.1/v1", "https://2130706433/v1", "https://0x7f000001/v1",
                         "https://0177.0.0.1/v1", "https://[::ffff:127.0.0.1]/v1",
                         "https://[0:0:0:0:0:0:0:1]/v1"] {
            #expect(throws: VersaillesError.self) {
                _ = try WindowsVisionConnection(endpoint: endpoint, model: "fixture", keyVariable: "FIXTURE", readKey: noKey)
            }
        }
    }

    @Test func hostedModelAliasesAreNotAcceptedByLocalTransport() {
        for model in ["fixture:cloud", "fixture-CLOUD"] {
            #expect(throws: VersaillesError.self) {
                _ = try WindowsVisionConnection(endpoint: "http://127.0.0.1:1234/v1", model: model,
                                                keyVariable: nil, readKey: noKey)
            }
        }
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

    @Test func canonicalRemoteIPDestinationsRemainExplicitHTTPS() throws {
        for endpoint in ["https://192.0.2.1/v1", "https://[2001:db8::1]/v1"] {
            let c = try WindowsVisionConnection(endpoint: endpoint, model: "fixture", keyVariable: "FIXTURE") { name in
                #expect(name == "FIXTURE")
                return "synthetic-only"
            }
            #expect(!c.isLoopback)
        }
    }

    @Test func onlyNamedKeyIsRead() throws {
        let c = try WindowsVisionConnection(endpoint: "https://example.invalid/v1", model: "fixture",
                                            keyVariable: "LUMIERE_FIXTURE") { name in
            #expect(name == "LUMIERE_FIXTURE")
            return "synthetic-only"
        }
        #expect(c.key?.reveal() == "synthetic-only")
        #expect(!c.isLoopback)
        #expect(c.endpoint.host == "example.invalid")
        #expect(!((try c.makeGenerator()).configuration.lockModel))
    }
}
