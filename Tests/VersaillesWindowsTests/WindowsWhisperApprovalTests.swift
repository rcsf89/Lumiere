import Foundation
import Testing
import VersaillesCore
@testable import VersaillesWindows

/// Synthetic structural fixtures, never approval evidence. These tests do
/// not load a model or read a file, and do not start a microphone or service.
@Suite("Whisper activation requires explicit opt-in and a build-pinned approval")
struct WindowsWhisperApprovalTests {
    private func syntheticManifest(approved: Bool = true, architecture: String = "windows-x64",
                                   weightsHash: String = WindowsWhisperApprovalManifest.candidateModelSHA256,
                                   weightsBytes: Int = WindowsWhisperApprovalManifest.candidateModelBytes,
                                   artifactHash: String = String(repeating: "a", count: 64)) throws -> Data {
        // Deliberately fabricated digests for parser-only testing; not
        // actual library/report hashes and not used by a release build.
        let fixtureDigest = String(repeating: "f", count: 64)
        let object: [String: Any] = [
            "schemaVersion": 1, "abi": "lumiere-whisper-v1", "architecture": architecture,
            "release": WindowsWhisperApprovalManifest.candidateRelease,
            "sourceCommit": WindowsWhisperApprovalManifest.candidateCommit,
            "engineLicense": "MIT", "staticLink": true, "cpuOnly": true,
            "engine": ["name": "whisper.lib", "sha256": artifactHash, "bytes": 42],
            "ggmlLibraries": [["name": "ggml.lib", "sha256": fixtureDigest, "bytes": 17]],
            "model": ["filename": "ggml-base.bin", "revision": WindowsWhisperApprovalManifest.candidateModelRevision,
                      "sha256": weightsHash, "bytes": weightsBytes, "multilingual": true, "license": "MIT"],
            "review": ["approved": approved, "staticReviewReportSHA256": fixtureDigest,
                       "dependencyInventorySHA256": fixtureDigest, "isolatedValidationReportSHA256": fixtureDigest],
        ]
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    @Test func disabledAndMissingPrerequisitesRefuseWithoutLoading() throws {
        #expect(!WindowsWhisperActivation.disabled.enabled)
        #expect(WindowsWhisperActivation.disabled.makeDecoder() == nil)
        #expect(WindowsWhisperActivation(enabled: true).makeDecoder() == nil)
        let fixture = try syntheticManifest()
        #expect(WindowsWhisperActivation(enabled: false, approvalManifestBytes: fixture,
                                        approvedModelBytes: Data([0])).makeDecoder() == nil)
        #expect(WindowsWhisperActivation(enabled: true, approvalManifestBytes: fixture,
                                        approvedModelBytes: Data([0])).makeDecoder() == nil)
    }

    @Test func candidateMetadataIsNecessaryButNotApproval() throws {
        let fixture = try syntheticManifest()
        // The shape alone is not trust: the ordinary native build refuses
        // the approved-looking fixture because its digest is not pinned.
        let parsed = try WindowsWhisperApprovalManifest.parseApproved(fixture)
        #expect(parsed.model.bytes == 147_951_465)
        #expect(!WindowsWhisperPortugalDecoder.engineIsCompiled)
        #expect(throws: VersaillesError.self) {
            _ = try WindowsWhisperApprovalManifest.verifyForThisBuild(fixture)
        }
    }

    @Test func wrongArchitectureWeightsAndUnapprovedTemplateAreRejected() throws {
        for bytes in [
            try syntheticManifest(approved: false),
            try syntheticManifest(architecture: "windows-arm64"),
            try syntheticManifest(weightsHash: String(repeating: "a", count: 64)),
            try syntheticManifest(weightsBytes: 147_951_464),
            try syntheticManifest(artifactHash: String(repeating: "0", count: 64)),
            Data(), Data(repeating: 0, count: WindowsWhisperApprovalManifest.maxManifestBytes + 1),
        ] {
            #expect(throws: VersaillesError.self) { _ = try WindowsWhisperApprovalManifest.parseApproved(bytes) }
        }
    }
}
