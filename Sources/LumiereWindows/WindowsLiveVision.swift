import Foundation
import LumiereCore

/// The command is accepted only from the typed invocation bar; never persist the choice.
enum WindowsLiveVisionCommand: Equatable {
    case invalid, request(String)
    static func parse(_ raw: String) -> Self? {
        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = input.lowercased()
        for prefix in ["/ver", "/watch"] where lower.hasPrefix(prefix) {
            let suffix = input.dropFirst(prefix.count)
            if let first = suffix.unicodeScalars.first, CharacterSet.alphanumerics.contains(first) { continue }
            guard suffix.first == " ", raw.utf8.count <= 4096,
                  !raw.unicodeScalars.contains(where: {
                      CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0)
                  }) else { return .invalid }
            let request = String(suffix).trimmingCharacters(in: .whitespaces)
            return request.isEmpty || request.hasPrefix("/") ? .invalid : .request(request)
        }
        return nil
    }
}

/// One optional sampler process-wide, with no queue. A sampler can finish its
/// logical turn while a render remains blocked; WindowsScopedRenderLane retains
/// the native render slot until that synchronous job actually exits.
final class WindowsVisualSampleSlot: @unchecked Sendable {
    static let shared = WindowsVisualSampleSlot()
    private let lock = NSLock()
    private var taken = false
    func acquire() -> Bool { lock.withLock {
        guard !taken else { return false }
        taken = true
        return true
    } }
    func release() { lock.withLock { taken = false } }
}

/// A change detector, not an image cache or an action receipt. A collision can only
/// miss a wake-up. Its caller always independently re-observes the current window.
struct WindowsVisualStamp: Equatable, Sendable {
    let count: Int
    let fingerprint: UInt64
    init?(_ bytes: Data) {
        guard !bytes.isEmpty, bytes.count <= 2 * 1024 * 1024 else { return nil }
        count = bytes.count
        // Same digest, read the contiguous Data bytes without boxing an
        // iterator or retaining a second encoded image.
        fingerprint = bytes.withUnsafeBytes { buffer in
            var value: UInt64 = 14_695_981_039_346_656_037
            let data = buffer.bindMemory(to: UInt8.self)
            for byte in data { value = (value ^ UInt64(byte)) &* 1_099_511_628_211 }
            return value
        }
    }
}

/// Scoped to the submitted turn's task tree, NOT the session. Extra frames are never
/// stored in ScreenObserver or passed to the planner, executor, network or filesystem.
final class WindowsLiveVisionPass: @unchecked Sendable {
    @TaskLocal static var current: WindowsLiveVisionPass?
    @TaskLocal static var sampling = false
    let proof: VerifiedWindowCapture
    private let authorized: @Sendable () -> Bool
    private let interested: @Sendable () async -> Bool
    private let changed: @Sendable (@Sendable () -> Bool) async -> Void
    private let lock = NSLock()
    private var retired = false
    private var started = false
    private var task: Task<Void, Never>?

    init(proof: VerifiedWindowCapture, authorized: @escaping @Sendable () -> Bool,
         interested: @escaping @Sendable () async -> Bool,
         changed: @escaping @Sendable (@Sendable () -> Bool) async -> Void) {
        self.proof = VerifiedWindowCapture(window: proof.window, generation: proof.generation, visualRequest: UUID())
        self.authorized = authorized
        self.interested = interested; self.changed = changed
    }

    var isCurrent: Bool {
        guard !Task.isCancelled, !lock.withLock({ retired }) else { return false }
        guard authorized() else { stop(); return false }
        return !lock.withLock { retired }
    }
    func accepts(_ value: VerifiedWindowCapture) -> Bool { value == proof && isCurrent }

    /// An older ordinary frame cannot satisfy a new watch request. Losing TaskLocal
    /// context cannot turn a watch image into an unrestricted ordinary image.
    static func permits(_ value: VerifiedWindowCapture, in pass: WindowsLiveVisionPass?) -> Bool {
        guard let pass else { return value.visualRequest == nil }
        return pass.accepts(value)
    }

    func stop() {
        let old = lock.withLock { () -> Task<Void, Never>? in
            retired = true
            defer { task = nil }
            return task
        }
        old?.cancel()
    }

    /// The caller already obtained an ordinary protected frame: no warm-up capture,
    /// polling thread or pixel access just from opening the panel. Store only its digest.
    @discardableResult func begin(baseline: WindowsVisualStamp,
               sample: @escaping @Sendable () async throws -> WindowsVisualStamp?,
               pause: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: .seconds(1)) },
               slot: WindowsVisualSampleSlot = .shared) -> Task<Void, Never>? {
        guard isCurrent else { return nil }
        return lock.withLock {
            guard !started, !retired else { return nil }
            started = true
            guard slot.acquire() else { return nil }
            task = Task { [weak self] in
                defer { slot.release() }
                guard let self else { return }
                await Self.$current.withValue(self) {
                    await Self.$sampling.withValue(true) {
                        var previous = baseline
                        for _ in 0..<5 {
                            do {
                                try await pause()
                                guard self.isCurrent else { return }
                                // The normal turn must still be observing. Otherwise don't read the desktop.
                                guard await self.interested(), self.isCurrent else { return }
                                guard let next = try await sample(), self.isCurrent else { return }
                                if next != previous {
                                    await self.changed { self.isCurrent }
                                    previous = next
                                }
                            } catch { return }
                        }
                    }
                }
            }
            return task
        }
    }
}
