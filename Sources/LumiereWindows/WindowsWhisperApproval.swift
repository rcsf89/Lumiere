import Foundation
import CWinNative
import LumiereCore
import LumiereProviders

/// The candidate inventory is not itself an approval. A future reviewed
/// build must embed a digest of a complete approval manifest and matching
/// model pins. The native bridge refuses every unpinned manifest, including
/// one locally edited to say "approved".
public struct WindowsWhisperApprovalManifest: Decodable, Equatable, Sendable {
    public struct Artifact: Decodable, Equatable, Sendable {
        public let name: String
        public let sha256: String
        public let bytes: Int
    }
    public struct Model: Decodable, Equatable, Sendable {
        public let filename: String
        public let revision: String
        public let sha256: String
        public let bytes: Int
        public let multilingual: Bool
        public let license: String
    }
    public struct Review: Decodable, Equatable, Sendable {
        public let approved: Bool
        public let staticReviewReportSHA256: String
        public let dependencyInventorySHA256: String
        public let isolatedValidationReportSHA256: String
    }
    public let schemaVersion: Int
    public let abi: String
    public let architecture: String
    public let release: String
    public let sourceCommit: String
    public let engineLicense: String
    public let staticLink: Bool
    public let cpuOnly: Bool
    public let engine: Artifact
    public let ggmlLibraries: [Artifact]
    public let model: Model
    public let review: Review

    /// A named reference ABI and exact upstream-published model candidate.
    /// No binary is installed, nor is the reference release a safety approval.
    public static let maxManifestBytes = 64 * 1024
    public static let candidateRelease = "v1.7.6"
    public static let candidateCommit = "a8d002cfd879315632a579e73f0148d06959de36"
    public static let candidateModelRevision = "fb5ed9369c26eaf08392504d8446da431e0fffb9"
    public static let candidateModelSHA256 = "60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe"
    public static let candidateModelBytes = 147_951_465

    private static func digest(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy {
            (48...57).contains($0) || (97...102).contains($0)
        } && value.utf8.contains { $0 != 48 }
    }

    private static func artifact(_ value: Artifact) -> Bool {
        // Only bare artifact labels, not paths to libraries or executables.
        !value.name.isEmpty && value.name.utf8.count <= 120 &&
        value.name.utf8.allSatisfy { (45...46).contains($0) || (48...57).contains($0)
            || (65...90).contains($0) || $0 == 95 || (97...122).contains($0) } &&
        value.name.lowercased().hasSuffix(".lib") &&
        !value.name.contains("..") &&
        value.bytes > 0 && digest(value.sha256)
    }

    /// Structural check only; a matching hash pin in an explicitly reviewed
    /// binary is still required. No file or network access.
    public static func parseApproved(_ bytes: Data) throws -> Self {
        guard !bytes.isEmpty, bytes.count <= maxManifestBytes,
              let value = try? JSONDecoder().decode(Self.self, from: bytes),
              value.schemaVersion == 1, value.abi == "lumiere-whisper-v1",
              value.architecture == "windows-x64",
              value.release == candidateRelease, value.sourceCommit == candidateCommit,
              value.engineLicense == "MIT", value.staticLink, value.cpuOnly,
              artifact(value.engine), (1...16).contains(value.ggmlLibraries.count),
              value.ggmlLibraries.allSatisfy(artifact),
              Set(([value.engine] + value.ggmlLibraries).map { $0.name.lowercased() }).count
                  == value.ggmlLibraries.count + 1,
              value.model.filename == "ggml-base.bin", value.model.revision == candidateModelRevision,
              value.model.sha256 == candidateModelSHA256, value.model.bytes == candidateModelBytes,
              value.model.multilingual, value.model.license == "MIT",
              value.review.approved, digest(value.review.staticReviewReportSHA256),
              digest(value.review.dependencyInventorySHA256), digest(value.review.isolatedValidationReportSHA256)
        else { throw LumiereError.providerUnavailable("O manifesto de aprovação do motor de voz local é inválido ou está incompleto.") }
        return value
    }

    /// The caller's assertion and the public inventory are not sufficient.
    /// The native binary must be the reviewed x64 build and pin the exact
    /// manifest bytes as well as the approved weights.
    static func verifyForThisBuild(_ bytes: Data) throws -> Self {
        #if !arch(x86_64)
        throw LumiereError.providerUnavailable("O candidato de voz local não foi aprovado para esta arquitetura.")
        #else
        guard WindowsWhisperPortugalDecoder.engineIsCompiled else {
            throw LumiereError.providerUnavailable("O motor de voz local não foi incluído nesta versão.")
        }
        let manifest = try parseApproved(bytes)
        let result = bytes.withUnsafeBytes { raw in
            manifest.model.sha256.withCString { sha in
                lumiere_win_whisper_verify_manifest(raw.bindMemory(to: UInt8.self).baseAddress,
                    raw.count, sha, manifest.model.bytes)
            }
        }
        guard result == 0 else {
            throw LumiereError.providerUnavailable("O manifesto de aprovação não pertence a esta compilação do motor de voz.")
        }
        return manifest
        #endif
    }
}

/// A composition-root opt-in. The default has no bytes, model path,
/// environment override, discovery, network, download or installed inference.
/// A future approved caller must explicitly supply the user's choice and
/// provisioned bytes. This API never obtains files or changes preferences.
public struct WindowsWhisperActivation: Sendable {
    public let enabled: Bool
    private let manifestBytes: Data?
    private let modelBytes: Data?

    public static let disabled = Self(enabled: false)
    public init(enabled: Bool = false, approvalManifestBytes: Data? = nil, approvedModelBytes: Data? = nil) {
        self.enabled = enabled
        self.manifestBytes = approvalManifestBytes
        self.modelBytes = approvedModelBytes
    }

    /// A non-nil decoder means composition eligibility, not speech readiness.
    /// VoicePipeline still calls prepare(), which checks the actual model
    /// SHA-256, loads the native model and allocates its state before opening
    /// a microphone. No engine is started by opening settings.
    // An approved distribution can carry immutable RCDATA resources instead
    // of reading a path from settings. This never searches the disk, downloads
    // weights or initialises inference. The first voice request calls prepare().
    /// Read the small approval manifest; inspect only the PE size entry of the weights.
    /// Does not map/read weights, open the microphone, hash the model or load inference.
    static func bundledMetadataEligible() -> Bool {
        guard WindowsWhisperPortugalDecoder.engineIsCompiled else { return false }
        var manifest: UnsafePointer<UInt8>?
        var manifestCount = 0, modelCount = 0
        guard lumiere_win_whisper_resource(1, &manifest, &manifestCount) == 0,
              let manifest, (1...WindowsWhisperApprovalManifest.maxManifestBytes).contains(manifestCount),
              lumiere_win_whisper_resource(2, nil, &modelCount) == 0,
              modelCount == WindowsWhisperApprovalManifest.candidateModelBytes else { return false }
        let bytes = Data(bytes: manifest, count: manifestCount)
        return (try? WindowsWhisperApprovalManifest.verifyForThisBuild(bytes)) != nil
    }

    public static func bundledDecoderIfAvailable() -> (any OfflinePortugalDecoder)? {
        guard WindowsWhisperPortugalDecoder.engineIsCompiled else { return nil }
        func resource(_ kind: Int32, maximum: Int) -> Data? {
            var bytes: UnsafePointer<UInt8>?
            var count = 0
            guard lumiere_win_whisper_resource(kind, &bytes, &count) == 0,
                  let bytes, count > 0, count <= maximum else { return nil }
            // The executable's resource mapping is immutable and process-lived.
            return Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: bytes), count: count, deallocator: .none)
        }
        guard let manifest = resource(1, maximum: WindowsWhisperApprovalManifest.maxManifestBytes),
              let model = resource(2, maximum: WindowsWhisperPortugalDecoder.maxModelBytes) else { return nil }
        return try? WindowsWhisperPortugalDecoder(approvalManifestBytes: manifest, approvedModelBytes: model)
    }

    public func makeDecoder() -> (any OfflinePortugalDecoder)? {
        guard enabled, let manifestBytes, let modelBytes else { return nil }
        return try? WindowsWhisperPortugalDecoder(approvalManifestBytes: manifestBytes,
                                                   approvedModelBytes: modelBytes)
    }
}

/// Supported local offline Whisper.cpp GGML model profiles for Windows.
public enum WindowsWhisperModelProfile: String, CaseIterable, Sendable {
    /// ~155 MB total, rápido em CPU.
    case base = "ggml-base.bin"
    /// ~195 MB total, boa precisão pt-PT.
    case smallQ5 = "ggml-small-q5_1.bin"
    /// ~560 MB total, excelente precisão pt-PT/EN/ES/FR.
    case largeV3TurboQ5 = "ggml-large-v3-turbo-q5_0.bin"

    public var displayName: String {
        switch self {
        case .base: return "ggml-base.bin (~155 MB)"
        case .smallQ5: return "ggml-small-q5_1.bin (~195 MB)"
        case .largeV3TurboQ5: return "ggml-large-v3-turbo-q5_0.bin (~560 MB)"
        }
    }

    public var estimatedDiskMB: Int {
        switch self {
        case .base: return 155
        case .smallQ5: return 195
        case .largeV3TurboQ5: return 560
        }
    }

    public var estimatedRamMB: Int {
        switch self {
        case .base: return 256
        case .smallQ5: return 384
        case .largeV3TurboQ5: return 950
        }
    }

    public static func from(rawOrDefault: String) -> WindowsWhisperModelProfile {
        let trimmed = rawOrDefault.trimmingCharacters(in: .whitespacesAndNewlines)
        return Self(rawValue: trimmed) ?? .base
    }
}

/// User-local preferences for offline Whisper model profile and local folder path.
/// The path is a preference only: never probe it or download a model when opening settings.
public enum WindowsWhisperLocalPreference {
    public static let modelProfileKey = "Lumiere.whisperModelProfile"
    public static let modelDirectoryKey = "Lumiere.whisperModelDirectory"

    /// Only the pinned multilingual base inside this executable is currently approved.
    /// Never treat an invalid, external or legacy choice as consent to use base.
    static func permitsBundledBase(defaults: UserDefaults = .standard) -> Bool {
        let profile = defaults.object(forKey: modelProfileKey), directory = defaults.object(forKey: modelDirectoryKey)
        return (profile == nil || (profile as? String) == WindowsWhisperModelProfile.base.rawValue) &&
               (directory == nil || (directory as? String) == "")
    }

    /// Does not expose a path or untrusted stored text to the UI.
    static func profileForDisplay(defaults: UserDefaults = .standard) -> String {
        guard let candidate = defaults.object(forKey: modelProfileKey) else { return WindowsWhisperModelProfile.base.rawValue }
        return (candidate as? String).flatMap(WindowsWhisperModelProfile.init(rawValue:))?.rawValue ?? "unavailable"
    }

    public static func modelProfile(defaults: UserDefaults = .standard) -> WindowsWhisperModelProfile {
        let raw = defaults.string(forKey: modelProfileKey) ?? ""
        return WindowsWhisperModelProfile.from(rawOrDefault: raw)
    }

    public static func setModelProfile(_ profile: WindowsWhisperModelProfile, defaults: UserDefaults = .standard) {
        defaults.set(profile.rawValue, forKey: modelProfileKey)
    }

    public static func modelDirectory(defaults: UserDefaults = .standard) -> String {
        (defaults.string(forKey: modelDirectoryKey) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func setModelDirectory(_ path: String, defaults: UserDefaults = .standard) {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            defaults.removeObject(forKey: modelDirectoryKey)
        } else {
            defaults.set(trimmed, forKey: modelDirectoryKey)
        }
    }

}
