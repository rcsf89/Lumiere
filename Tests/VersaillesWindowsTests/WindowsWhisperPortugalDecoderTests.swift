import Foundation
import Testing
import VersaillesCore
import VersaillesProviders
@testable import VersaillesWindows

/// These cases deliberately do not load a model, access a microphone,
/// connect to a service, or use a real recording.
@Suite("Whisper local PT-PT: provisioning and refusal")
struct WindowsWhisperPortugalDecoderTests {
    @Test func unprovisionedProductRefusesBeforeSessionOrCapture() async {
        let provider = OfflinePortugalSpeechProvider()
        #expect(await provider.supportedLocales().isEmpty)
        await #expect(throws: VersaillesError.self) {
            _ = try await provider.makeSession(locale: "pt-PT", format: OfflinePortugalSpeechProvider.format)
        }
    }

    @Test func defaultNativeBuildHasNoDecoder() throws {
        // Once a separately approved and reviewed build deliberately enables
        // the native branch this assertion must change in that build's tests.
        #expect(!WindowsWhisperPortugalDecoder.engineIsCompiled)
        #expect(throws: VersaillesError.self) {
            _ = try WindowsWhisperPortugalDecoder(approvalManifestBytes: Data(), approvedModelBytes: Data([1, 2, 3]))
        }
    }

    @Test func emptyWeightsCannotProvisionARecognizer() throws {
        #expect(throws: VersaillesError.self) {
            _ = try WindowsWhisperPortugalDecoder(approvalManifestBytes: Data(), approvedModelBytes: Data())
        }
    }
}
