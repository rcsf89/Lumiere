import Foundation

// MARK: - Semantic Versioning & Windows OS Version

/// Semantic version (`MAJOR.MINOR.PATCH` with optional `-prerelease`) aligned with
/// `scripts/package-windows.ps1` and SemVer 2.0.0 ordering.
public struct LumiereSemVer: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let prerelease: String?

    public var isPrerelease: Bool { prerelease != nil }

    public init(major: Int, minor: Int, patch: Int, prerelease: String? = nil) throws {
        guard (0...99_999).contains(major),
              (0...99_999).contains(minor),
              (0...99_999).contains(patch) else {
            throw WindowsUpdateValidationError.invalidVersion("\(major).\(minor).\(patch)")
        }
        if let prerelease {
            guard Self.isValidPrerelease(prerelease) else {
                throw WindowsUpdateValidationError.invalidVersion("\(major).\(minor).\(patch)-\(prerelease)")
            }
        }
        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prerelease
    }

    /// Parses `"1.2.3"`, `"v1.2.3"`, or `"1.2.3-rc.1"`.
    public init?(_ text: String) {
        let trimmed = text.hasPrefix("v") ? String(text.dropFirst()) : text
        guard !trimmed.isEmpty, !trimmed.contains("+") else { return nil }

        let corePart: Substring
        let prereleasePart: String?
        if let dashIndex = trimmed.firstIndex(of: "-") {
            corePart = trimmed[..<dashIndex]
            let tail = String(trimmed[trimmed.index(after: dashIndex)...])
            guard Self.isValidPrerelease(tail) else { return nil }
            prereleasePart = tail
        } else {
            corePart = trimmed[...]
            prereleasePart = nil
        }

        let parts = corePart.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var numbers: [Int] = []
        numbers.reserveCapacity(3)
        for part in parts {
            guard (1...5).contains(part.count),
                  part.utf8.allSatisfy({ (48...57).contains($0) }),
                  part.count == 1 || part.first != "0",
                  let value = Int(part) else {
                return nil
            }
            numbers.append(value)
        }

        self.major = numbers[0]
        self.minor = numbers[1]
        self.patch = numbers[2]
        self.prerelease = prereleasePart
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let parsed = LumiereSemVer(raw) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid semantic version: \(raw)"
            )
        }
        self = parsed
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }

    public var description: String {
        if let prerelease {
            return "\(major).\(minor).\(patch)-\(prerelease)"
        }
        return "\(major).\(minor).\(patch)"
    }

    public static func < (lhs: LumiereSemVer, rhs: LumiereSemVer) -> Bool {
        if (lhs.major, lhs.minor, lhs.patch) != (rhs.major, rhs.minor, rhs.patch) {
            return (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
        }
        switch (lhs.prerelease, rhs.prerelease) {
        case (nil, nil):
            return false
        case (_?, nil):
            // Prerelease always has lower precedence than the matching stable release.
            return true
        case (nil, _?):
            return false
        case let (left?, right?):
            return comparePrerelease(left, right)
        }
    }

    private static func isValidPrerelease(_ value: String) -> Bool {
        guard (1...32).contains(value.utf8.count) else { return false }
        let identifiers = value.split(separator: ".", omittingEmptySubsequences: false)
        guard !identifiers.isEmpty else { return false }
        for id in identifiers {
            guard !id.isEmpty,
                  id.utf8.allSatisfy({
                      (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45
                  }) else {
                return false
            }
            // SemVer 2.0.0: numeric identifiers MUST NOT include leading zeroes.
            let isNumeric = id.utf8.allSatisfy { (48...57).contains($0) }
            if isNumeric && id.count > 1 && id.first == "0" {
                return false
            }
        }
        return true
    }

    private static func comparePrerelease(_ lhs: String, _ rhs: String) -> Bool {
        let leftParts = lhs.split(separator: ".", omittingEmptySubsequences: false)
        let rightParts = rhs.split(separator: ".", omittingEmptySubsequences: false)
        let sharedCount = min(leftParts.count, rightParts.count)
        for index in 0..<sharedCount {
            let l = leftParts[index]
            let r = rightParts[index]
            if l == r { continue }
            let lNum = l.utf8.allSatisfy({ (48...57).contains($0) }) ? Int(l) : nil
            let rNum = r.utf8.allSatisfy({ (48...57).contains($0) }) ? Int(r) : nil
            switch (lNum, rNum) {
            case let (ln?, rn?):
                return ln < rn
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                return l < r
            }
        }
        return leftParts.count < rightParts.count
    }
}

/// Windows OS version tuple (`major.minor.build`, e.g. `10.0.19041` for Windows 10 2004
/// or `10.0.22000` for Windows 11 21H2).
public struct WindowsOSVersion: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let build: Int

    public init(major: Int, minor: Int, build: Int) {
        self.major = major
        self.minor = minor
        self.build = build
    }

    public init?(_ text: String) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        let numbers = parts.compactMap { part -> Int? in
            guard (1...6).contains(part.count),
                  part.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
            return Int(part)
        }
        guard numbers.count == 3 else { return nil }
        self.major = numbers[0]
        self.minor = numbers[1]
        self.build = numbers[2]
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let parsed = WindowsOSVersion(raw) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid Windows OS version: \(raw)"
            )
        }
        self = parsed
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }

    public var description: String { "\(major).\(minor).\(build)" }

    public static func < (lhs: WindowsOSVersion, rhs: WindowsOSVersion) -> Bool {
        (lhs.major, lhs.minor, lhs.build) < (rhs.major, rhs.minor, rhs.build)
    }

    public static let windows10_2004 = WindowsOSVersion(major: 10, minor: 0, build: 19041)
    public static let windows11_21H2 = WindowsOSVersion(major: 10, minor: 0, build: 22000)
}

// MARK: - Signed Update Manifest Model

public enum WindowsArchitecture: String, Codable, Hashable, Sendable, CaseIterable {
    case x64 = "x64"
    case arm64 = "arm64"

    public static var current: WindowsArchitecture {
        #if arch(arm64)
        return .arm64
        #else
        return .x64
        #endif
    }
}

public enum WindowsUpdateChannel: String, Codable, Hashable, Sendable {
    case stable = "stable"
    case beta = "beta"
    /// Local unsigned QA builds produced by `scripts/package-windows.ps1`.
    /// Never accepted by the auto-update policy.
    case unsignedDevelopment = "unsigned-development"
}

/// Required Authenticode identity for a Windows update candidate.
public struct AuthenticodeRequirement: Codable, Hashable, Sendable {
    public let publisherName: String
    public let certificateThumbprintSHA256: String
    public let requireTimestamp: Bool

    public init(
        publisherName: String,
        certificateThumbprintSHA256: String,
        requireTimestamp: Bool = true
    ) {
        self.publisherName = publisherName
        self.certificateThumbprintSHA256 = certificateThumbprintSHA256
        self.requireTimestamp = requireTimestamp
    }
}

/// Candidate metadata. JSON parsing does not authenticate the publisher; the staged payload must pass Authenticode.
public struct WindowsUpdateManifest: Codable, Hashable, Sendable {
    public static let supportedSchemaVersion = 1
    public static let maxManifestBytes = 256 * 1024
    public static let maxPayloadBytes: Int64 = 512 * 1024 * 1024
    public static let maxReleaseNotesBytes = 64 * 1024

    public let schemaVersion: Int
    public let version: LumiereSemVer
    public let channel: WindowsUpdateChannel
    public let architecture: WindowsArchitecture
    public let downloadURL: URL
    public let sha256: String
    public let payloadBytes: Int64
    public let minimumWindowsVersion: WindowsOSVersion
    public let releaseNotes: String
    public let authenticode: AuthenticodeRequirement
    public let sourceCommit: String?

    public init(
        schemaVersion: Int = supportedSchemaVersion,
        version: LumiereSemVer,
        channel: WindowsUpdateChannel,
        architecture: WindowsArchitecture,
        downloadURL: URL,
        sha256: String,
        payloadBytes: Int64,
        minimumWindowsVersion: WindowsOSVersion,
        releaseNotes: String,
        authenticode: AuthenticodeRequirement,
        sourceCommit: String? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.version = version
        self.channel = channel
        self.architecture = architecture
        self.downloadURL = downloadURL
        self.sha256 = sha256
        self.payloadBytes = payloadBytes
        self.minimumWindowsVersion = minimumWindowsVersion
        self.releaseNotes = releaseNotes
        self.authenticode = authenticode
        self.sourceCommit = sourceCommit
    }

    /// Parses raw JSON bytes with strict size bounds; does not perform policy validation.
    public static func parse(_ data: Data) throws -> WindowsUpdateManifest {
        guard !data.isEmpty, data.count <= maxManifestBytes else {
            throw WindowsUpdateValidationError.manifestTooLarge
        }
        do {
            return try JSONDecoder().decode(WindowsUpdateManifest.self, from: data)
        } catch {
            throw WindowsUpdateValidationError.invalidManifestJSON
        }
    }
}

// MARK: - Validation Policy & Errors

public enum WindowsUpdateValidationError: Error, Equatable, Sendable {
    case invalidVersion(String)
    case manifestTooLarge
    case invalidManifestJSON
    case unsupportedSchemaVersion(Int)
    case unapprovedChannel(WindowsUpdateChannel)
    case insecureTransport(String)
    case untrustedHost(String)
    case invalidDigest
    case invalidPayloadSize(Int64)
    case releaseNotesTooLong
    case invalidSourceCommit
    case missingAuthenticodeRequirement
    case publisherMismatch(expected: String, actual: String)
    case thumbprintMismatch(expected: String, actual: String)
    case architectureMismatch(expected: WindowsArchitecture, actual: WindowsArchitecture)
    case downgradeRejected(current: LumiereSemVer, candidate: LumiereSemVer)
    case sameVersionNotNewer(current: LumiereSemVer)
    case prereleaseRejectedOnStableChannel(LumiereSemVer)
    case unsupportedWindowsVersion(required: WindowsOSVersion, current: WindowsOSVersion)
}

/// Strict transport, channel, architecture, version, and Authenticode policy.
public struct WindowsUpdatePolicy: Equatable, Sendable {
    public static let defaultTrustedHosts: Set<String> = [
        "api.github.com",
        "github.com",
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com",
    ]

    public let trustedHosts: Set<String>
    public let allowedChannels: Set<WindowsUpdateChannel>
    public let expectedPublisherName: String
    public let expectedThumbprintSHA256: String
    public let maxPayloadBytes: Int64

    public init(
        trustedHosts: Set<String> = defaultTrustedHosts,
        allowedChannels: Set<WindowsUpdateChannel> = [.stable],
        expectedPublisherName: String,
        expectedThumbprintSHA256: String,
        maxPayloadBytes: Int64 = WindowsUpdateManifest.maxPayloadBytes
    ) {
        self.trustedHosts = Set(trustedHosts.map { $0.lowercased() })
        self.allowedChannels = allowedChannels
        self.expectedPublisherName = expectedPublisherName
        self.expectedThumbprintSHA256 = expectedThumbprintSHA256.lowercased()
        self.maxPayloadBytes = min(maxPayloadBytes, WindowsUpdateManifest.maxPayloadBytes)
    }

    /// Enforces HTTPS-only, default TLS port (443), no embedded credentials, and trusted host allowlist.
    public func allowsURL(_ url: URL) throws {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" else {
            throw WindowsUpdateValidationError.insecureTransport(url.scheme ?? "")
        }
        guard url.user == nil, url.password == nil else {
            throw WindowsUpdateValidationError.insecureTransport("credentials-in-url")
        }
        if let port = url.port, port != 443 {
            throw WindowsUpdateValidationError.insecureTransport("port-\(port)")
        }
        guard let host = url.host?.lowercased(), !host.isEmpty else {
            throw WindowsUpdateValidationError.untrustedHost("")
        }
        guard isTrustedHost(host) else {
            throw WindowsUpdateValidationError.untrustedHost(host)
        }
    }

    /// Rejects redirects that downgrade transport or leave the trusted host allowlist.
    public func validateRedirect(from original: URL, to destination: URL) throws {
        try allowsURL(original)
        try allowsURL(destination)
    }

    /// Validates a parsed manifest against transport, version, architecture, OS, and Authenticode requirements.
    public func validate(
        manifest: WindowsUpdateManifest,
        currentVersion: LumiereSemVer,
        currentArchitecture: WindowsArchitecture = .current,
        currentWindowsVersion: WindowsOSVersion
    ) throws {
        guard manifest.schemaVersion == WindowsUpdateManifest.supportedSchemaVersion else {
            throw WindowsUpdateValidationError.unsupportedSchemaVersion(manifest.schemaVersion)
        }
        // Unsigned development channel is never eligible for auto-update.
        guard manifest.channel != .unsignedDevelopment,
              allowedChannels.contains(manifest.channel) else {
            throw WindowsUpdateValidationError.unapprovedChannel(manifest.channel)
        }
        if manifest.channel == .stable && manifest.version.isPrerelease {
            throw WindowsUpdateValidationError.prereleaseRejectedOnStableChannel(manifest.version)
        }
        guard manifest.architecture == currentArchitecture else {
            throw WindowsUpdateValidationError.architectureMismatch(
                expected: currentArchitecture,
                actual: manifest.architecture
            )
        }
        if manifest.version < currentVersion {
            throw WindowsUpdateValidationError.downgradeRejected(
                current: currentVersion,
                candidate: manifest.version
            )
        }
        if manifest.version == currentVersion {
            throw WindowsUpdateValidationError.sameVersionNotNewer(current: currentVersion)
        }
        guard currentWindowsVersion >= manifest.minimumWindowsVersion else {
            throw WindowsUpdateValidationError.unsupportedWindowsVersion(
                required: manifest.minimumWindowsVersion,
                current: currentWindowsVersion
            )
        }

        try allowsURL(manifest.downloadURL)

        guard PureSwiftSHA256.isValidHexDigest(manifest.sha256) else {
            throw WindowsUpdateValidationError.invalidDigest
        }
        guard manifest.payloadBytes > 0, manifest.payloadBytes <= maxPayloadBytes else {
            throw WindowsUpdateValidationError.invalidPayloadSize(manifest.payloadBytes)
        }
        guard manifest.releaseNotes.utf8.count <= WindowsUpdateManifest.maxReleaseNotesBytes else {
            throw WindowsUpdateValidationError.releaseNotesTooLong
        }
        if let commit = manifest.sourceCommit {
            guard Self.isValidCommitHash(commit) else {
                throw WindowsUpdateValidationError.invalidSourceCommit
            }
        }

        // Authenticode requirements are mandatory and must match the pinned publisher identity.
        guard !expectedPublisherName.isEmpty,
              PureSwiftSHA256.isValidHexDigest(expectedThumbprintSHA256),
              !manifest.authenticode.publisherName.isEmpty,
              PureSwiftSHA256.isValidHexDigest(manifest.authenticode.certificateThumbprintSHA256),
              manifest.authenticode.requireTimestamp else {
            throw WindowsUpdateValidationError.missingAuthenticodeRequirement
        }
        guard manifest.authenticode.publisherName == expectedPublisherName else {
            throw WindowsUpdateValidationError.publisherMismatch(
                expected: expectedPublisherName,
                actual: manifest.authenticode.publisherName
            )
        }
        guard manifest.authenticode.certificateThumbprintSHA256.lowercased() == expectedThumbprintSHA256 else {
            throw WindowsUpdateValidationError.thumbprintMismatch(
                expected: expectedThumbprintSHA256,
                actual: manifest.authenticode.certificateThumbprintSHA256.lowercased()
            )
        }
    }

    private func isTrustedHost(_ host: String) -> Bool {
        for allowed in trustedHosts {
            if allowed.hasPrefix(".") {
                if host.hasSuffix(allowed) && host.count > allowed.count {
                    return true
                }
            } else if host == allowed {
                return true
            }
        }
        return false
    }

    private static func isValidCommitHash(_ value: String) -> Bool {
        let count = value.utf8.count
        guard count == 40 || count == 64 else { return false }
        return value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

// MARK: - Portable Pure Swift SHA-256 (FIPS 180-4)

/// Pure Swift FIPS 180-4 SHA-256 implementation requiring no Apple CryptoKit or platform C crypto library.
public struct PureSwiftSHA256: Sendable {
    private static let k: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ]

    private static let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)

    private var h0: UInt32 = 0x6a09e667
    private var h1: UInt32 = 0xbb67ae85
    private var h2: UInt32 = 0x3c6ef372
    private var h3: UInt32 = 0xa54ff53a
    private var h4: UInt32 = 0x510e527f
    private var h5: UInt32 = 0x9b05688c
    private var h6: UInt32 = 0x1f83d9ab
    private var h7: UInt32 = 0x5be0cd19
    private var buffer: [UInt8] = []
    private var totalBytes: UInt64 = 0

    public init() {
        buffer.reserveCapacity(64)
    }

    public static func isValidHexDigest(_ value: String) -> Bool {
        value.utf8.count == 64 &&
        value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } &&
        value.utf8.contains { $0 != 48 }
    }

    public mutating func update(_ data: Data) {
        data.withUnsafeBytes { raw in
            update(raw)
        }
    }

    public mutating func update(_ raw: UnsafeRawBufferPointer) {
        guard let base = raw.baseAddress, !raw.isEmpty else { return }
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        var offset = 0
        let count = raw.count
        totalBytes &+= UInt64(count)

        if !buffer.isEmpty {
            let needed = 64 - buffer.count
            let take = min(needed, count)
            for i in 0..<take {
                buffer.append(bytes[i])
            }
            offset += take
            if buffer.count == 64 {
                buffer.withUnsafeBufferPointer { compress($0.baseAddress!) }
                buffer.removeAll(keepingCapacity: true)
            }
        }

        while offset + 64 <= count {
            compress(bytes.advanced(by: offset))
            offset += 64
        }

        while offset < count {
            buffer.append(bytes[offset])
            offset += 1
        }
    }

    public mutating func finalizeHex() -> String {
        let bitLength = totalBytes &* 8
        buffer.append(0x80)
        if buffer.count > 56 {
            while buffer.count < 64 { buffer.append(0) }
            buffer.withUnsafeBufferPointer { compress($0.baseAddress!) }
            buffer.removeAll(keepingCapacity: true)
        }
        while buffer.count < 56 { buffer.append(0) }
        for shift in stride(from: 56, through: 0, by: -8) {
            buffer.append(UInt8(truncatingIfNeeded: bitLength >> shift))
        }
        buffer.withUnsafeBufferPointer { compress($0.baseAddress!) }
        buffer.removeAll(keepingCapacity: true)

        let words = [h0, h1, h2, h3, h4, h5, h6, h7]
        var output: [UInt8] = []
        output.reserveCapacity(64)
        for word in words {
            for shift in stride(from: 24, through: 0, by: -8) {
                let byte = Int((word >> shift) & 0xff)
                output.append(Self.hexDigits[byte >> 4])
                output.append(Self.hexDigits[byte & 0x0f])
            }
        }
        return String(decoding: output, as: UTF8.self)
    }

    public static func hash(data: Data) -> String {
        var hasher = PureSwiftSHA256()
        hasher.update(data)
        return hasher.finalizeHex()
    }

    /// Streams a file in 64 KiB chunks, enforcing `maxBytes` so oversized payloads are rejected without
    /// loading the entire installer into memory.
    public static func hash(fileAt url: URL, maxBytes: Int64) throws -> (sha256: String, bytes: Int64) {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = PureSwiftSHA256()
        var total: Int64 = 0
        while true {
            guard let chunk = try handle.read(upToCount: 65_536), !chunk.isEmpty else { break }
            total += Int64(chunk.count)
            if total > maxBytes {
                throw WindowsUpdateValidationError.invalidPayloadSize(total)
            }
            hasher.update(chunk)
        }
        return (hasher.finalizeHex(), total)
    }

    private mutating func compress(_ block: UnsafePointer<UInt8>) {
        var w = [UInt32](repeating: 0, count: 64)
        for i in 0..<16 {
            let j = i * 4
            w[i] = (UInt32(block[j]) << 24)
                | (UInt32(block[j + 1]) << 16)
                | (UInt32(block[j + 2]) << 8)
                | UInt32(block[j + 3])
        }
        for i in 16..<64 {
            let s0 = Self.rotr(w[i - 15], 7) ^ Self.rotr(w[i - 15], 18) ^ (w[i - 15] >> 3)
            let s1 = Self.rotr(w[i - 2], 17) ^ Self.rotr(w[i - 2], 19) ^ (w[i - 2] >> 10)
            w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
        }

        var a = h0, b = h1, c = h2, d = h3
        var e = h4, f = h5, g = h6, h = h7

        for i in 0..<64 {
            let s1 = Self.rotr(e, 6) ^ Self.rotr(e, 11) ^ Self.rotr(e, 25)
            let ch = (e & f) ^ ((~e) & g)
            let temp1 = h &+ s1 &+ ch &+ Self.k[i] &+ w[i]
            let s0 = Self.rotr(a, 2) ^ Self.rotr(a, 13) ^ Self.rotr(a, 22)
            let maj = (a & b) ^ (a & c) ^ (b & c)
            let temp2 = s0 &+ maj

            h = g
            g = f
            f = e
            e = d &+ temp1
            d = c
            c = b
            b = a
            a = temp1 &+ temp2
        }

        h0 &+= a
        h1 &+= b
        h2 &+= c
        h3 &+= d
        h4 &+= e
        h5 &+= f
        h6 &+= g
        h7 &+= h
    }

    @inline(__always)
    private static func rotr(_ x: UInt32, _ n: UInt32) -> UInt32 {
        (x >> n) | (x << (32 - n))
    }
}
