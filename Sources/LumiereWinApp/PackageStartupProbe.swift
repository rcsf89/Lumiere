import Foundation
import LumiereCore
import WinSDK

/// Explicit, offline QA probe of this *packaged* entry point. No session, UI,
/// user settings, provider, microphone, capture, network or helper process.
enum PackageStartupProbe {
    struct Manifest: Decodable {
        let schemaVersion: Int
        let product, version, sourceHead, architecture, channel: String
    }
    struct Receipt: Encodable {
        let schemaVersion = 1
        let mode = "package-startup"
        let version, revision: String
        let checks: [String: Bool]
        let exitCode: Int32
    }
    private enum Fault: Error { case image, manifest, probe }

    private static func imagePath(_ handle: HMODULE?) throws -> URL {
        var path = [WCHAR](repeating: 0, count: 32_768)
        let count = path.withUnsafeMutableBufferPointer {
            GetModuleFileNameW(handle, $0.baseAddress, DWORD($0.count))
        }
        guard count > 0, Int(count) < path.count else { throw Fault.image }
        return URL(fileURLWithPath: String(decoding: path.prefix(Int(count)), as: UTF16.self))
    }

    private static func readManifest(_ directory: URL) throws -> Manifest {
        let file = try FileHandle(forReadingFrom: directory.appendingPathComponent("payload-manifest.json"))
        defer { try? file.close() }
        let limit = 1_048_576
        guard try file.seekToEnd() <= UInt64(limit) else { throw Fault.manifest }
        try file.seek(toOffset: 0)
        guard var bytes = try file.read(upToCount: limit + 1), bytes.count <= limit else { throw Fault.manifest }
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes.removeFirst(3) }
        let m = try JSONDecoder().decode(Manifest.self, from: bytes)
        guard m.schemaVersion == 1, m.product == "Lumière", m.architecture == "x64", m.channel == "unsigned-development",
              m.version.range(of: #"\A[0-9]{1,5}\.[0-9]{1,5}\.[0-9]{1,5}(?:-[a-zA-Z0-9.-]{1,32})?\z"#, options: .regularExpression) != nil,
              m.sourceHead.range(of: #"\A(?:[a-f0-9]{40}|[a-f0-9]{64})\z"#, options: .regularExpression) != nil
        else { throw Fault.manifest }
        return m
    }

    private static func isLoadedBesideImage(_ module: String, directory: URL) -> Bool {
        let name = Array(module.utf16) + [0]
        guard let handle = name.withUnsafeBufferPointer({ GetModuleHandleW($0.baseAddress) }),
              let actual = try? imagePath(handle) else { return false }
        let expected = directory.appendingPathComponent(module).standardizedFileURL.path
        return actual.standardizedFileURL.path.caseInsensitiveCompare(expected) == .orderedSame
    }

    /// Returns nil for ordinary startup. Malformed diagnostic requests never
    /// fall through to opening the normal desktop shell.
    static func runIfRequested(_ arguments: [String]) -> Int32? {
        let args = Array(arguments.dropFirst())
        guard args.contains(where: { $0.lowercased().hasPrefix("--qa-self-test") }) else { return nil }
        guard args == ["--qa-self-test"] else { return 64 }
        var version = "", revision = ""
        var checks: [String: Bool] = [:]
        let status: Int32
        do {
            let folder = try imagePath(nil).deletingLastPathComponent()
            let manifest = try readManifest(folder)
            version = manifest.version
            revision = manifest.sourceHead
            // Check actual loaded-image paths, not just filenames on disk.
            checks["localSwiftCore"] = isLoadedBesideImage("swiftCore.dll", directory: folder)
            checks["localFoundation"] = isLoadedBesideImage("Foundation.dll", directory: folder)
            let area = Rect(x: -48, y: 8, width: 40, height: 24)
            let nearby = Rect(x: -30, y: 26, width: 64, height: 12)
            checks["fixtureGeometry"] = area.intersection(nearby) == Rect(x: -30, y: 26, width: 22, height: 6)
            let sample = AudioChunk(format: AudioFormat(sampleRate: 16_000, channelCount: 1, encoding: .pcmInt16),
                                    data: Data([0, 0, 1, 0]), hostTimeNanos: 0)
            let roundTrip = try JSONDecoder().decode(AudioChunk.self, from: JSONEncoder().encode(sample))
            checks["fixturePCM"] = roundTrip == sample
            guard checks.values.allSatisfy({ $0 }) else { throw Fault.probe }
            status = 0
        } catch { status = 2 }
        // No arbitrary output path or free-form exception text. If writing the
        // receipt fails, the caller must never treat an empty pipe as success.
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(Receipt(version: version, revision: revision, checks: checks, exitCode: status))
            try FileHandle.standardOutput.write(contentsOf: data)
        } catch { return 3 }
        return status
    }
}
