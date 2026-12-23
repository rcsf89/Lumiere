import Foundation
import Dispatch
import CWinNative

/// Registry metadata only. Selling a voice as "installed" must not imply that
/// a synthesis has succeeded, that the engine is authenticated, or that speech
/// recognition is available.
public struct WindowsSapiPortugalVoice: Equatable, Sendable {
    public let id: String
    public let name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
}

public enum WindowsSapiPortugalVoices {
    private final class Collector {
        var entries: [WindowsSapiPortugalVoice] = []
    }

    private static let callback: lumiere_win_voice_callback = { id, name, context in
        guard let id, let name, let context,
              let identifier = String(validatingCString: id),
              let label = String(validatingCString: name) else { return }
        let collector = Unmanaged<Collector>.fromOpaque(context).takeUnretainedValue()
        if collector.entries.count < 256 {
            collector.entries.append(.init(id: identifier, name: label))
        }
    }

    static func valid(_ text: String, maxBytes: Int) -> Bool {
        !text.isEmpty && text.utf8.count <= maxBytes &&
            !text.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    /// Reject controls and duplicates; do not normalize the ID (a distinct
    /// token must never be selected just because two names look similar).
    public static func displayEntries(_ entries: [WindowsSapiPortugalVoice]) -> [WindowsSapiPortugalVoice] {
        let ordered = entries.prefix(256).filter {
            valid($0.id, maxBytes: 2048) && valid($0.name, maxBytes: 512)
        }.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
        var seen = Set<Data>()
        return ordered.filter { seen.insert(Data($0.id.utf8)).inserted }
    }

    public static func installed() async -> [WindowsSapiPortugalVoice] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let collector = Collector()
                // Native enumeration is synchronous; callback does not outlive
                // the collector or the COM enumeration.
                let count = lumiere_win_sapi_portugal_voices(callback,
                    Unmanaged.passUnretained(collector).toOpaque())
                continuation.resume(returning: count < 0 ? [] : displayEntries(collector.entries))
            }
        }
    }
}

/// A missing key means the local chooser has not been used; an explicitly
/// stored empty string means the user chose automatic (Portugal only).
/// Missing/unusable previously selected tokens remain selected, so the app
/// cannot silently switch away from that voice.
public enum WindowsSapiPortugalPreference {
    public static let key = "Lumiere.sapiPortugalVoiceID"
    private static let invalidStoredID = "Lumiere.invalidVoiceToken"

    public static func storedID(in defaults: UserDefaults = .standard) -> String? {
        guard let raw = defaults.object(forKey: key) else { return nil }
        guard let id = raw as? String, id.isEmpty || WindowsSapiPortugalVoices.valid(id, maxBytes: 2048) else {
            // A corrupted preference is a failed exact selection, never an
            // automatic fallback or permission to use a remote voice.
            return invalidStoredID
        }
        return id
    }

    public static func accepts(_ requested: String, previous: String?,
                               installed: [WindowsSapiPortugalVoice]) -> Bool {
        requested.isEmpty || (WindowsSapiPortugalVoices.valid(requested, maxBytes: 2048)
            && (previous.map { $0.utf8.elementsEqual(requested.utf8) } == true
                || installed.contains { $0.id.utf8.elementsEqual(requested.utf8) }))
    }

    public static func isPortugal(_ locale: String) -> Bool {
        locale.replacingOccurrences(of: "_", with: "-").lowercased() == "pt-pt"
    }

    /// A separately configured voice provider remains a distinct choice
    /// until the user expressly selects a local Portugal voice. The local
    /// mode itself can never route speech to a configured provider.
    public static func useSapi(locale: String, localOnly: Bool,
                               hasExplicitRemote: Bool, storedLocalID: String?) -> Bool {
        if localOnly || !hasExplicitRemote { return true }
        return isPortugal(locale) && storedLocalID != nil
    }
}
