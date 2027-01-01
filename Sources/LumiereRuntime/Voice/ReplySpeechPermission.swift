import Foundation
import LumiereCore
import LumierePlatform

/// Outputs that can enforce the same ticket at their actual device boundary.
public protocol ReplyScopedAudioOutput: AudioOutput {
    func stopRevokedOutput() async
    func play(_ chunks: AsyncThrowingStream<AudioChunk, Error>, permission: ReplySpeechPermission) async throws
}

/// A non-persistent permission for one spoken response. A mute/unmute sequence
/// never revives a queued utterance: a newly enabled speaker needs a new ticket.
public struct ReplySpeechPermission: Sendable {
    private let check: @Sendable () -> Bool
    public static let unrestricted = Self { true }
    public init(check: @escaping @Sendable () -> Bool) { self.check = check }
    public var isCurrent: Bool { check() }
    public func requiring(_ current: @escaping @Sendable () -> Bool) -> Self {
        Self { self.isCurrent && current() }
    }
}

// One actor-owned generation, readable by speech/device tasks without
// touching actor state. A later native gesture carries a different ticket;
// an automatic follow-up of the same ticket still needs a fresh generation.
final class ReplySpeechGenerationLease: @unchecked Sendable {
    private let lock = NSLock()
    private var current = true
    var isCurrent: Bool { lock.withLock { current } }
    func revoke() { lock.withLock { current = false } }
}

public final class ReplySpeechGate: @unchecked Sendable {
    private let lock = NSLock()
    private var revision: UInt64 = 1
    private var silent: Bool
    public init(textOnly: Bool) { silent = textOnly }
    public var selection: (textOnly: Bool, revision: UInt64) {
        lock.withLock { (silent, revision) }
    }
    public func select(textOnly: Bool) {
        lock.withLock {
            guard silent != textOnly else { return }
            guard revision < .max - 1 else { revision = .max; silent = true; return }
            revision += 1
            silent = textOnly
        }
    }
    public func permit() -> ReplySpeechPermission? {
        let issued = selection
        guard !issued.textOnly else { return nil }
        return ReplySpeechPermission { [self] in
            lock.withLock { !silent && revision == issued.revision }
        }
    }
}
