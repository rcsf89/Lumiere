import Foundation
import VersaillesCore
import VersaillesPlatform
import VersaillesRuntime

// MARK: - Local Action Summary Builder

/// Safe aggregate summary of local actions for Windows UI display.
///
/// Built over `MinimalActionSummary` so it never retains or emits typed text,
/// URLs, credentials, window titles, element labels, file paths, or error strings.
public struct WindowsLocalActionSummary: Equatable, Sendable {
    public var sessionGeneration: UInt64
    public var countsByKind: [ActionSummaryKind: UInt64]
    public var countsByResult: [MinimalActionSummary.Result: UInt64]
    public var reportedEffects: UInt64
    public var unverifiedEffects: UInt64
    public var undoneCount: UInt64
    public var totalActions: UInt64

    public init(
        sessionGeneration: UInt64,
        countsByKind: [ActionSummaryKind: UInt64],
        countsByResult: [MinimalActionSummary.Result: UInt64],
        reportedEffects: UInt64,
        unverifiedEffects: UInt64,
        undoneCount: UInt64 = 0
    ) {
        self.sessionGeneration = sessionGeneration
        self.countsByKind = countsByKind
        self.countsByResult = countsByResult
        self.reportedEffects = reportedEffects
        self.unverifiedEffects = unverifiedEffects
        self.undoneCount = undoneCount
        self.totalActions = countsByResult.values.reduce(0) { acc, next in
            acc > UInt64.max - next ? UInt64.max : acc + next
        }
    }

    /// Safe PT-PT summary text containing only aggregate counters and session tag.
    public var localText: String {
        var lines: [String] = [
            "Resumo local da sessão #\(sessionGeneration) (contagens agregadas, sem dados sensíveis)",
            "Total de acções: \(totalActions)",
        ]
        for kind in ActionSummaryKind.allCases {
            lines.append("\(kind.label): \(countsByKind[kind, default: 0])")
        }
        for result in MinimalActionSummary.Result.allCases {
            lines.append("\(result.label): \(countsByResult[result, default: 0])")
        }
        lines.append("Efeitos indicados pelo executor: \(reportedEffects)")
        lines.append("Efeitos desconhecidos: \(unverifiedEffects)")
        if undoneCount > 0 {
            lines.append("Acções anuladas: \(undoneCount)")
        }
        return lines.joined(separator: "\n")
    }
}

/// Builds privacy-preserving local action summaries from `MinimalActionSummary`,
/// raw `(Action, ActionOutcome, Bool?)` records, or `ActionJournal`.
public struct WindowsLocalActionSummaryBuilder: Sendable {
    private var summary = MinimalActionSummary()
    private var undoneCount: UInt64 = 0
    public let sessionGeneration: UInt64

    public init(sessionGeneration: UInt64 = 0) {
        self.sessionGeneration = sessionGeneration
    }

    /// Records one action outcome without storing any action payload, text, URL, or identifier.
    public mutating func record(action: Action, outcome: ActionOutcome, effectApplied: Bool?) {
        summary.record(action: action, result: MinimalActionSummary.Result(outcome: outcome), effectApplied: effectApplied)
    }

    /// Records one action using an explicit `MinimalActionSummary.Result`.
    public mutating func record(action: Action, result: MinimalActionSummary.Result, effectApplied: Bool?) {
        summary.record(action: action, result: result, effectApplied: effectApplied)
    }

    /// Records an undo counter increment without retaining any payload.
    public mutating func recordUndone() {
        if undoneCount < UInt64.max { undoneCount += 1 }
    }

    public func build() -> WindowsLocalActionSummary {
        var kinds: [ActionSummaryKind: UInt64] = [:]
        for kind in ActionSummaryKind.allCases {
            kinds[kind] = summary.count(kind)
        }
        var results: [MinimalActionSummary.Result: UInt64] = [:]
        for result in MinimalActionSummary.Result.allCases {
            results[result] = summary.count(result)
        }
        return WindowsLocalActionSummary(
            sessionGeneration: sessionGeneration,
            countsByKind: kinds,
            countsByResult: results,
            reportedEffects: summary.reportedEffects,
            unverifiedEffects: summary.unverifiedEffects,
            undoneCount: undoneCount
        )
    }

    /// Builds a safe aggregate directly from an `ActionJournal`.
    public static func build(from journal: ActionJournal, sessionGeneration: UInt64) async -> WindowsLocalActionSummary {
        let minimal = await journal.minimizedSummary()
        let entries = await journal.entries()
        let undone = UInt64(entries.filter(\.undone).count)
        var kinds: [ActionSummaryKind: UInt64] = [:]
        for kind in ActionSummaryKind.allCases {
            kinds[kind] = minimal.count(kind)
        }
        var results: [MinimalActionSummary.Result: UInt64] = [:]
        for result in MinimalActionSummary.Result.allCases {
            results[result] = minimal.count(result)
        }
        return WindowsLocalActionSummary(
            sessionGeneration: sessionGeneration,
            countsByKind: kinds,
            countsByResult: results,
            reportedEffects: minimal.reportedEffects,
            unverifiedEffects: minimal.unverifiedEffects,
            undoneCount: undone
        )
    }
}

// MARK: - Explicit Media Player Selection Policy

/// One audio-capable process observed on Windows, evaluated for explicit media control.
public struct WindowsAudioSessionCandidate: Equatable, Sendable {
    public var pid: Int32
    public var executablePath: String?
    public var displayName: String
    public var isPlaying: Bool
    public var isCapturingMicrophone: Bool
    public var isForeground: Bool
    public var isOwnProcess: Bool

    public init(
        pid: Int32,
        executablePath: String?,
        displayName: String,
        isPlaying: Bool,
        isCapturingMicrophone: Bool = false,
        isForeground: Bool = false,
        isOwnProcess: Bool = false
    ) {
        self.pid = pid
        self.executablePath = executablePath
        self.displayName = displayName
        self.isPlaying = isPlaying
        self.isCapturingMicrophone = isCapturingMicrophone
        self.isForeground = isForeground
        self.isOwnProcess = isOwnProcess
    }
}

/// Outcome of explicit media player selection: refuses blind media-key hijacking.
public enum WindowsMediaPlayerSelection: Equatable, Sendable {
    /// Unambiguous eligible media player selected.
    case selected(WindowsAudioSessionCandidate)
    /// No eligible media player is active (or matches the explicit request).
    case noneEligible
    /// Multiple eligible media players are active and none was explicitly named.
    case ambiguous([WindowsAudioSessionCandidate])
    /// The targeted process is a call app, active microphone user, or game — never hijack.
    case blockedNonMedia(pid: Int32)
}

/// Explicit media player selection policy for Windows.
///
/// Guarantees no blind media-key hijacking:
/// - Never targets the assistant's own process.
/// - Never targets call apps, microphone-capturing processes, or games
///   (aligned with `CoreAudioPlaybackProbe.countsAsMedia`).
/// - Refuses when multiple eligible players are active without an explicit player name.
public enum WindowsMediaPlayerSelectionPolicy {
    public static func select(
        from candidates: [WindowsAudioSessionCandidate],
        explicitPlayerName: String? = nil
    ) -> WindowsMediaPlayerSelection {
        let external = candidates.filter { !$0.isOwnProcess && $0.pid > 0 }

        if let explicit = explicitPlayerName.map(ScreenIntentResolver.normalizedName), !explicit.isEmpty {
            let named = external.filter { matches($0, normalizedName: explicit) }
            guard !named.isEmpty else { return .noneEligible }
            let eligible = named.filter(isEligibleMedia)
            if eligible.isEmpty, let blocked = named.first {
                return .blockedNonMedia(pid: blocked.pid)
            }
            if eligible.count == 1, let only = eligible.first {
                return .selected(only)
            }
            // If one is actively playing and the others are idle, prefer the unique active instance.
            let playing = eligible.filter(\.isPlaying)
            if playing.count == 1, let onlyPlaying = playing.first {
                return .selected(onlyPlaying)
            }
            return .ambiguous(eligible)
        }

        // Without an explicit player name, only actively playing eligible media players count.
        let active = external.filter(\.isPlaying)
        guard !active.isEmpty else { return .noneEligible }

        let eligible = active.filter(isEligibleMedia)
        if eligible.isEmpty, let blocked = active.first {
            return .blockedNonMedia(pid: blocked.pid)
        }
        if eligible.count == 1, let only = eligible.first {
            return .selected(only)
        }
        return .ambiguous(eligible)
    }

    static func isEligibleMedia(_ candidate: WindowsAudioSessionCandidate) -> Bool {
        guard !candidate.isOwnProcess, !candidate.isCapturingMicrophone else { return false }
        return CoreAudioPlaybackProbe.countsAsMedia(path: candidate.executablePath)
    }

    private static func matches(_ candidate: WindowsAudioSessionCandidate, normalizedName: String) -> Bool {
        let display = ScreenIntentResolver.normalizedName(candidate.displayName)
        if display == normalizedName { return true }
        if let path = candidate.executablePath {
            let stem = ScreenIntentResolver.normalizedName(executableStem(ofPath: path))
            if stem == normalizedName { return true }
        }
        return false
    }
}

// MARK: - Window / Monitor Selection & Session Recovery Helpers

/// Pure window and monitor selection helpers aligned with `WindowsScopeSelection`
/// and `WindowsCaptureGate`.
enum WindowsWindowAndMonitorSelector {
    static func selectMonitor(requested: DisplayID?, in monitors: [DisplayMonitors]) throws -> DisplayMonitors {
        try WindowsScopeSelection.monitor(requested, in: monitors)
    }

    /// Selects a unique, verified, non-own window observation, optionally enforcing
    /// a required PID, pinned HWND token, and full containment inside `monitor`.
    static func selectWindow(
        candidates: [WindowsWindowObservation],
        pinned: Int?,
        requiredPID: Int32?,
        excluding ownPIDs: Set<Int32>,
        on monitor: DisplayMonitors? = nil
    ) throws -> WindowsWindowObservation {
        let eligible = candidates.filter { obs in
            obs.pid > 0
                && obs.token != 0
                && !ownPIDs.contains(obs.pid)
                && (requiredPID == nil || obs.pid == requiredPID)
                && obs.frame.size.width > 0
                && obs.frame.size.height > 0
        }
        let token = try WindowsScopeSelection.window(eligible.map(\.token), pinned: pinned)
        guard let selected = eligible.first(where: { $0.token == token }) else {
            throw WindowsCaptureGate.unavailable
        }
        if let monitor {
            let footprint = Rect(
                x: Double(monitor.left),
                y: Double(monitor.top),
                width: Double(monitor.width),
                height: Double(monitor.height)
            )
            guard footprint.intersection(selected.frame) == selected.frame else {
                throw WindowsCaptureGate.unavailable
            }
        }
        return selected
    }
}

/// Session recovery evaluation aligned with `WindowsSessionBoundary` and `WindowsCaptureGate`.
///
/// A revoked `WindowsSessionBoundary` can never be reopened; recovery always
/// requires constructing a fresh boundary and coordinator with a new generation.
public enum WindowsSessionRecoveryPolicy {
    public enum RecoveryReason: String, Equatable, Sendable {
        case boundaryRevoked
        case captureGateInvalidated
        case windowChanged
        case displayDisconnected
        case cancelled
    }

    public enum RecoveryDecision: Equatable, Sendable {
        case continueSession(generation: UInt64)
        case rebuildRequired(reason: RecoveryReason)
        case halted(reason: RecoveryReason)
    }

    static func evaluate(
        boundary: WindowsSessionBoundary,
        expectedWindow: WindowsWindowObservation?,
        currentWindow: WindowsWindowObservation?,
        requestedDisplay: DisplayID?,
        monitors: [DisplayMonitors],
        requiresCapture: Bool,
        isCancelled: Bool = false
    ) -> RecoveryDecision {
        if isCancelled {
            return .halted(reason: .cancelled)
        }
        guard boundary.isActive else {
            return .rebuildRequired(reason: .boundaryRevoked)
        }
        if requiresCapture {
            guard boundary.allowsCapture,
                  let ticket = try? boundary.captureGate.ticket(),
                  ticket == boundary.generation else {
                return .rebuildRequired(reason: .captureGateInvalidated)
            }
        }
        if let requestedDisplay {
            guard (try? WindowsScopeSelection.monitor(requestedDisplay, in: monitors)) != nil else {
                return .halted(reason: .displayDisconnected)
            }
        }
        if let expectedWindow {
            guard let currentWindow, currentWindow == expectedWindow else {
                return .halted(reason: .windowChanged)
            }
        }
        return .continueSession(generation: boundary.generation)
    }
}
