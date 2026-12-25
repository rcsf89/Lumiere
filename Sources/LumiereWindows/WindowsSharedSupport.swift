import Foundation
import Dispatch
import WinSDK
import CWinNative
import LumiereCore
import LumierePlatform
import LumiereRuntime

// What the files shared with the Mac layer (see `Package.swift`) ask of the system, under the names they use.

enum ShortcutTrace {
    static func log(_ message: String, level: LogLevel = .info, category: String = "") { WindowsTrace.log(message) }

    /// Windows has no consent UI for transcript logging. An upstream debug
    /// preference must not cause typed or recognised text to be copied to stderr.
    static let transcripts = TranscriptDebugLog.disabled
}

/// The part of Apple's lock that the shared files use.
final class OSAllocatedUnfairLock<State>: @unchecked Sendable {
    private let lock = NSLock()
    private var state: State

    init(initialState: State) { state = initialState }

    func withLock<Result>(_ body: (inout State) throws -> Result) rethrows -> Result {
        lock.lock()
        defer { lock.unlock() }
        return try body(&state)
    }
}

/// Apple's serial queue that is also the executor of an actor, over a plain one.
final class DispatchSerialQueue: SerialExecutor {
    private let queue: DispatchQueue

    init(label: String, qos: DispatchQoS) { queue = DispatchQueue(label: label, qos: qos) }

    func async(_ work: @escaping @Sendable () -> Void) { queue.async(execute: work) }
    func sync(_ work: () -> Void) { queue.sync(execute: work) }
    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        queue.async { job.runSynchronously(on: self.asUnownedSerialExecutor()) }
    }
    /// What `assumeIsolated` asks when the work was put on the queue directly and not by the actor.
    func checkIsolated() { dispatchPrecondition(condition: .onQueue(queue)) }
}

// MARK: - Safety gate

extension SessionGateEnrichment {
    public static func generalPasteboardText() -> String? {
        guard OpenClipboard(nil) else { return nil }
        defer { _ = CloseClipboard() }
        guard let handle = GetClipboardData(UINT(CF_UNICODETEXT)), let memory = GlobalLock(handle) else {
            // Files, pictures and what could not be read stay unknown, and the gate asks.
            return CountClipboardFormats() == 0 ? "" : nil
        }
        defer { _ = GlobalUnlock(handle) }
        let units = UnsafeRawBufferPointer(start: memory, count: Int(GlobalSize(handle))).bindMemory(to: WCHAR.self)
        return String(decoding: units.prefix { $0 != 0 }, as: UTF16.self)
    }
}

extension ApplicationDeclaration {
    /// Programs whose whole purpose is conversation. Windows programs declare nothing of the kind, so they are listed.
    private static let conversations: Set<String> = [
        "whatsapp", "whatsapp.root", "telegram", "discord", "discordptb", "discordcanary", "slack", "ms-teams", "teams", "outlook",
        "olk", "hxoutlook", "thunderbird", "signal", "messenger", "skype", "wechat", "weixin", "line", "viber", "element", "zoom",
    ]
    private static let editors: Set<String> = [
        "notepad", "notepad++", "winword", "excel", "powerpnt", "onenote", "code", "devenv", "sublime_text", "wordpad",
        "soffice.bin", "obsidian", "mspaint", "photoshop", "illustrator", "gimp", "acrobat", "explorer",
    ]

    @Sendable
    public static func installed(_ app: AppRef) async -> ApplicationDeclaration? {
        let stem = executableStem(ofPath: app.bundleID ?? app.name).lowercased()
        if conversations.contains(stem) { return .init(category: "public.app-category.social-networking") }
        if editors.contains(stem) { return .init(category: "public.app-category.productivity", editsDocuments: true) }
        return nil
    }
}

extension WebPageReader {
    @Sendable
    public static func read(_ app: AppRef) async -> WebPageFacts? {
        WindowsAccessibilityReader.page(of: app).map { WebPageFacts(url: $0.url, title: $0.title) }
    }
}

// MARK: - Sound

/// Reads volume/mute metadata and, when available, instantaneous peaks
/// from the Windows shared-mode audio engine. No capture and no sound.
public struct CoreAudioPlaybackProbe: MediaPlaybackProbing {
    public init() {}

    public func isAudioPlaying() async -> Bool? {
        // Without the list of who has the microphone open a call could pass for music.
        guard let capturing = Self.processes(capturing: true) else { return nil }
        return Self.classify(samples: Self.renderSamples(), ownPID: ProcessInfo.processInfo.processIdentifier, mutedIsSilent: true) { pid in
            !capturing.contains(pid) && Self.countsAsMedia(path: processExecutablePath(pid: pid))
        }
    }

    public func isAnySoundPlaying() async -> Bool? { Self.anotherProcessIsAudible() }

    public static func anotherProcessIsAudible() -> Bool? {
        classify(samples: renderSamples(), ownPID: ProcessInfo.processInfo.processIdentifier, mutedIsSilent: false) { _ in true }
    }

    enum RenderSample: Int32 {
        case muted = 0
        case peakPresent = 1
        case quietSample = 2
        case unknown = 3
    }

    /// Keep a sample per session (not merely per PID). Two outputs of the
    /// same process can differ: one known peak outweighs a muted session.
    /// No reliable peak is unknown, not silence; in particular this must
    /// not clear the sound guard for spoken confirmations.
    static func classify(samples: [(pid: Int32, state: RenderSample)]?, ownPID: Int32,
                         mutedIsSilent: Bool, include: (Int32) -> Bool) -> Bool? {
        guard let samples else { return nil }
        var uncertain = false
        for sample in samples where sample.pid != ownPID && include(sample.pid) {
            switch sample.state {
            case .muted:
                // A muted known session can have no shared-mode output, but
                // cannot prove there is no exclusive or otherwise unenumerated
                // sound. Do not relax the spoken-confirmation guard.
                if !mutedIsSilent { uncertain = true }
            case .peakPresent: return true
            case .quietSample, .unknown: uncertain = true
            }
        }
        return uncertain ? nil : false
    }

    private static func renderSamples() -> [(pid: Int32, state: RenderSample)]? {
        var pids = [UInt32](repeating: 0, count: 64)
        var states = [Int32](repeating: RenderSample.unknown.rawValue, count: pids.count)
        let count = lumiere_win_render_samples(&pids, &states, Int32(pids.count))
        guard count >= 0, count <= pids.count else { return nil }
        return zip(pids.prefix(Int(count)), states.prefix(Int(count))).map {
            (pid: Int32(bitPattern: $0.0), state: RenderSample(rawValue: $0.1) ?? .unknown)
        }
    }

    private static let callApps: Set<String> = [
        "zoom", "teams", "ms-teams", "discord", "slack", "whatsapp", "whatsapp.root", "skype", "ciscocollabhost", "webex", "signal",
    ]

    /// Whether the sound of a process is something to play or pause: not a call and not a game.
    static func countsAsMedia(path: String?) -> Bool {
        guard let path = path?.lowercased() else { return true }
        return !callApps.contains(executableStem(ofPath: path)) && !path.contains("\\steamapps\\")
    }

    private static func processes(capturing: Bool) -> Set<Int32>? {
        var pids = [UInt32](repeating: 0, count: 64)
        let count = lumiere_win_audio_processes(capturing ? 1 : 0, &pids, Int32(pids.count))
        guard count >= 0, count <= pids.count else { return nil }
        return Set(pids.prefix(Int(count)).map { Int32(bitPattern: $0) }).subtracting([ProcessInfo.processInfo.processIdentifier])
    }
}

/// The volume of the outputs of this computer, by the id Windows gives each.
public struct SystemSoundOutput: SoundOutput {
    public init() {}

    public func outputToLower() -> String? { nativeString(lumiere_win_output_to_lower()) }

    public func volume(of output: String) -> Float? {
        let level = lumiere_win_output_volume(output)
        return level >= 0 ? level : nil
    }

    public func setVolume(_ volume: Float, of output: String) -> Bool {
        lumiere_win_set_output_volume(output, volume) != 0
    }
}

// MARK: - Browser history

/// Finds history databases by their shape in the person's application data.
enum BrowserHistorySources {
    static func locate(environment: [String: String] = ProcessInfo.processInfo.environment) -> [URL] {
        let manager = FileManager.default
        func folders(in folder: URL) -> [URL] {
            ((try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
                .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        }
        var found: [URL] = []
        for variable in ["LOCALAPPDATA", "APPDATA"] {
            guard let root = environment[variable].map({ URL(fileURLWithPath: $0, isDirectory: true) }) else { continue }
            // <vendor>\[<product>\]; the vendor's own folder counts too, for a product without one.
            for holder in folders(in: root).flatMap({ [$0] + folders(in: $0) }) {
                // Chromium family: User Data\<profile>\History; Opera keeps its profile in the product's folder.
                for profile in folders(in: holder.appendingPathComponent("User Data")) + [holder, holder.appendingPathComponent("Default")] {
                    let name = profile.lastPathComponent
                    if name == "Default" || name.hasPrefix("Profile ") || name.hasPrefix("Opera ") {
                        found.append(profile.appendingPathComponent("History"))
                    }
                }
                // Firefox family: Profiles\<profile>\places.sqlite.
                found += folders(in: holder.appendingPathComponent("Profiles")).map { $0.appendingPathComponent("places.sqlite") }
            }
        }
        var seen: Set<URL> = []
        return found.filter { seen.insert($0).inserted && manager.fileExists(atPath: $0.path) }
    }
}
