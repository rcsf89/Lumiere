import Foundation
import VersaillesCore
import VersaillesPlatform
import VersaillesProviders

/// One spoken sentence or clause with its exact character and UTF-16 offsets in the written reply.
public struct WindowsSpeechSegment: Equatable, Sendable {
    public let index: Int
    public let text: String
    /// 0-based `Character` offset in the original written reply (inclusive).
    public let characterStartOffset: Int
    /// 0-based `Character` offset in the original written reply (exclusive).
    public let characterEndOffset: Int
    /// 0-based UTF-16 code unit offset in the original written reply.
    public let utf16StartOffset: Int
    /// Length in UTF-16 code units.
    public let utf16Length: Int

    public init(
        index: Int,
        text: String,
        characterStartOffset: Int,
        characterEndOffset: Int,
        utf16StartOffset: Int,
        utf16Length: Int
    ) {
        self.index = index
        self.text = text
        self.characterStartOffset = characterStartOffset
        self.characterEndOffset = characterEndOffset
        self.utf16StartOffset = utf16StartOffset
        self.utf16Length = utf16Length
    }
}

/// Lifecycle state for pausable/resumable Windows PT-PT speech playback.
public enum WindowsSpeechPlaybackPhase: String, Equatable, Sendable {
    case idle
    case speaking
    case paused
    case completed
    case failed
    case cancelled
}

/// Immutable snapshot of the speech pause/resume state.
public struct WindowsSpeechResumeSnapshot: Equatable, Sendable {
    public let phase: WindowsSpeechPlaybackPhase
    /// Full written reply; always preserved on pause, completion, or failure. Cleared on cancel.
    public let writtenReply: String
    public let locale: String
    public let selectedVoiceID: String?
    public let segments: [WindowsSpeechSegment]
    public let currentSegmentIndex: Int
    /// Exact 0-based `Character` offset in `writtenReply` where playback is positioned.
    public let currentCharacterOffset: Int
    public let lastErrorMessage: String?

    /// True when playback is paused with remaining segments to speak.
    public var canResume: Bool {
        phase == .paused && currentSegmentIndex < segments.count && currentCharacterOffset < writtenReply.count
    }

    /// Exact remaining text from `currentCharacterOffset` to the end of `writtenReply`.
    public var remainingText: String {
        guard phase == .speaking || phase == .paused || phase == .failed else { return "" }
        guard currentCharacterOffset < writtenReply.count else { return "" }
        let start = writtenReply.index(writtenReply.startIndex, offsetBy: max(0, currentCharacterOffset))
        return String(writtenReply[start...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Deterministic sentence and clause segmenter that preserves exact character and UTF-16 offsets.
public enum WindowsSpeechTextSegmenter {
    private static let sentenceTerminators: Set<Character> = [".", "!", "?", "…"]
    private static let clauseDelimiters: Set<Character> = [";", ":", ","]

    public static func segment(_ text: String, maxClauseCharacters: Int = 220) -> [WindowsSpeechSegment] {
        guard !text.isEmpty else { return [] }
        let limit = max(32, maxClauseCharacters)
        let chars = Array(text)
        let n = chars.count

        // Precompute UTF-16 cumulative offsets per Character index.
        var utf16Offsets = [Int](repeating: 0, count: n + 1)
        for i in 0..<n {
            utf16Offsets[i + 1] = utf16Offsets[i] + chars[i].utf16.count
        }

        var rawRanges: [(start: Int, end: Int)] = []
        var segStart = 0

        func skipLeadingWhitespace(_ idx: Int) -> Int {
            var cur = idx
            while cur < n && chars[cur].isWhitespace { cur += 1 }
            return cur
        }

        func appendTrimmedRange(_ start: Int, _ end: Int) {
            var s = start
            var e = end
            while s < e && chars[s].isWhitespace { s += 1 }
            while e > s && chars[e - 1].isWhitespace { e -= 1 }
            guard s < e else { return }
            if e - s <= limit {
                rawRanges.append((s, e))
                return
            }
            // Split overly long sentence at clause punctuation or whitespace.
            var cursor = s
            while cursor < e {
                let remaining = e - cursor
                if remaining <= limit {
                    rawRanges.append((cursor, e))
                    break
                }
                let searchEnd = cursor + limit
                var splitAt: Int?
                // Prefer clause punctuation (; : ,) within the window.
                var probe = searchEnd - 1
                while probe > cursor + limit / 3 {
                    if clauseDelimiters.contains(chars[probe]) {
                        splitAt = probe + 1
                        break
                    }
                    probe -= 1
                }
                // Fallback to whitespace boundary.
                if splitAt == nil {
                    probe = searchEnd
                    while probe > cursor {
                        if chars[probe - 1].isWhitespace {
                            splitAt = probe
                            break
                        }
                        probe -= 1
                    }
                }
                let cut = splitAt ?? searchEnd
                var partEnd = cut
                while partEnd > cursor && chars[partEnd - 1].isWhitespace { partEnd -= 1 }
                if partEnd > cursor {
                    rawRanges.append((cursor, partEnd))
                }
                cursor = skipLeadingWhitespace(cut)
            }
        }

        segStart = skipLeadingWhitespace(0)
        var i = segStart
        while i < n {
            let ch = chars[i]
            if ch == "\n" || ch == "\r" {
                appendTrimmedRange(segStart, i)
                i += 1
                segStart = skipLeadingWhitespace(i)
                i = segStart
                continue
            }
            if sentenceTerminators.contains(ch) {
                // Do not split decimal numbers like "3.14".
                if ch == ".", i > segStart, i + 1 < n,
                   chars[i - 1].isNumber, chars[i + 1].isNumber {
                    i += 1
                    continue
                }
                // Keep consecutive punctuation (e.g. "..." or "?!") and closing quotes attached.
                var end = i + 1
                while end < n && (sentenceTerminators.contains(chars[end]) || chars[end] == "\"" || chars[end] == "»" || chars[end] == ")") {
                    end += 1
                }
                appendTrimmedRange(segStart, end)
                segStart = skipLeadingWhitespace(end)
                i = segStart
                continue
            }
            i += 1
        }
        if segStart < n {
            appendTrimmedRange(segStart, n)
        }

        return rawRanges.enumerated().map { idx, range in
            let slice = String(chars[range.start..<range.end])
            let utf16Start = utf16Offsets[range.start]
            let utf16Len = utf16Offsets[range.end] - utf16Start
            return WindowsSpeechSegment(
                index: idx,
                text: slice,
                characterStartOffset: range.start,
                characterEndOffset: range.end,
                utf16StartOffset: utf16Start,
                utf16Length: utf16Len
            )
        }
    }
}

/// Thread-safe pause/resume state tracker for Windows PT-PT speech playback.
///
/// Guarantees:
/// - Strictly enforces European Portuguese (`pt-PT`) local voice selection with zero fallback
///   to `pt-BR` or remote/cloud providers.
/// - Tracks exact segment index and character offset so `pause()` and `resume()` continue from
///   the exact point where playback stopped.
/// - Always preserves `writtenReply` when synthesis or playback fails.
/// - `cancel()` clears playback state cleanly.
public final class WindowsSpeechResumeState: @unchecked Sendable {
    private static let forbiddenRemotePrefixes = [
        "http://", "https://", "cloud:", "remote:", "azure:", "openai:", "elevenlabs:", "google:",
    ]

    private let lock = NSLock()
    private var phase: WindowsSpeechPlaybackPhase = .idle
    private var writtenReply: String = ""
    private var locale: String = "pt-PT"
    private var selectedVoiceID: String?
    private var segments: [WindowsSpeechSegment] = []
    private var currentSegmentIndex: Int = 0
    private var currentCharacterOffset: Int = 0
    private var lastErrorMessage: String?

    public init() {}

    /// Current immutable state snapshot.
    public func snapshot() -> WindowsSpeechResumeSnapshot {
        lock.withLock { snapshotLocked() }
    }

    /// Validates PT-PT-only voice policy, segments `text`, and begins a speaking session.
    ///
    /// On policy violation (e.g. `pt-BR` or remote voice ID), preserves `writtenReply` in `.failed`
    /// state and throws `VersaillesError` without falling back to any other voice.
    @discardableResult
    public func begin(
        text: String,
        locale: String = "pt-PT",
        voiceID: String? = WindowsSapiPortugalPreference.storedID()
    ) throws -> WindowsSpeechResumeSnapshot {
        try lock.withLock {
            self.writtenReply = text
            self.locale = locale
            self.selectedVoiceID = voiceID
            self.segments = []
            self.currentSegmentIndex = 0
            self.currentCharacterOffset = 0
            self.lastErrorMessage = nil

            guard WindowsSapiPortugalPreference.isPortugal(locale) else {
                let message = "Só é permitida leitura local em português de Portugal (pt-PT). A resposta continua disponível por escrito."
                self.phase = .failed
                self.lastErrorMessage = message
                throw VersaillesError.unsupported(message)
            }

            if let voiceID, !voiceID.isEmpty {
                let lower = voiceID.lowercased()
                let isRemote = Self.forbiddenRemotePrefixes.contains { lower.hasPrefix($0) }
                guard !isRemote, WindowsSapiPortugalVoices.valid(voiceID, maxBytes: 2048) else {
                    let message = "A voz local portuguesa selecionada é inválida. A resposta continua disponível por escrito; não foi usada outra voz."
                    self.phase = .failed
                    self.lastErrorMessage = message
                    throw VersaillesError.invalidInput(message)
                }
            }

            let segmented = WindowsSpeechTextSegmenter.segment(text)
            self.segments = segmented
            if segmented.isEmpty {
                self.phase = .completed
                self.currentCharacterOffset = text.count
            } else {
                self.phase = .speaking
                self.currentSegmentIndex = 0
                self.currentCharacterOffset = segmented[0].characterStartOffset
            }
            return snapshotLocked()
        }
    }

    /// Pauses active speech at the current segment or an explicit character offset within `writtenReply`.
    @discardableResult
    public func pause(atCharacterOffset characterOffset: Int? = nil) -> WindowsSpeechResumeSnapshot {
        lock.withLock {
            guard phase == .speaking else { return snapshotLocked() }
            phase = .paused
            if let characterOffset {
                let clamped = min(writtenReply.count, max(currentCharacterOffset, characterOffset))
                currentCharacterOffset = clamped
                if let matchingIndex = segments.firstIndex(where: { clamped < $0.characterEndOffset }) {
                    currentSegmentIndex = matchingIndex
                } else {
                    currentSegmentIndex = segments.count
                }
            }
            return snapshotLocked()
        }
    }

    /// Resumes paused speech from the exact stored segment and character offset.
    ///
    /// Returns the segment to speak, the exact slice of that segment starting at `currentCharacterOffset`,
    /// and the updated snapshot.
    public func resume() throws -> (
        segment: WindowsSpeechSegment,
        textFromOffset: String,
        snapshot: WindowsSpeechResumeSnapshot
    ) {
        try lock.withLock {
            guard WindowsSapiPortugalPreference.isPortugal(locale) else {
                let message = "Só é permitida leitura local em português de Portugal (pt-PT). A resposta continua disponível por escrito."
                phase = .failed
                lastErrorMessage = message
                throw VersaillesError.unsupported(message)
            }
            guard phase == .paused, currentSegmentIndex < segments.count else {
                throw VersaillesError.invalidInput("Não existe leitura em pausa para retomar.")
            }
            phase = .speaking
            lastErrorMessage = nil
            let segment = segments[currentSegmentIndex]
            let sliceStartInSegment = max(0, currentCharacterOffset - segment.characterStartOffset)
            let textFromOffset: String
            if sliceStartInSegment == 0 {
                textFromOffset = segment.text
            } else if sliceStartInSegment < segment.text.count {
                let idx = segment.text.index(segment.text.startIndex, offsetBy: sliceStartInSegment)
                textFromOffset = String(segment.text[idx...]).trimmingCharacters(in: .whitespaces)
            } else {
                textFromOffset = segment.text
            }
            return (segment, textFromOffset, snapshotLocked())
        }
    }

    /// Marks `index` as finished speaking and advances to the next segment (or `.completed`).
    @discardableResult
    public func markSegmentCompleted(_ index: Int) -> WindowsSpeechResumeSnapshot {
        lock.withLock {
            guard phase == .speaking, index == currentSegmentIndex else { return snapshotLocked() }
            let next = index + 1
            currentSegmentIndex = next
            if next >= segments.count {
                phase = .completed
                currentCharacterOffset = writtenReply.count
            } else {
                currentCharacterOffset = segments[next].characterStartOffset
            }
            return snapshotLocked()
        }
    }

    /// Records a synthesis or playback error while strictly preserving `writtenReply` and current offset.
    @discardableResult
    public func recordFailure(_ message: String) -> WindowsSpeechResumeSnapshot {
        lock.withLock {
            phase = .failed
            lastErrorMessage = message
            return snapshotLocked()
        }
    }

    /// Cancels playback and clears all text, segments, and offset state.
    @discardableResult
    public func cancel() -> WindowsSpeechResumeSnapshot {
        lock.withLock {
            phase = .cancelled
            writtenReply = ""
            segments = []
            currentSegmentIndex = 0
            currentCharacterOffset = 0
            lastErrorMessage = nil
            return snapshotLocked()
        }
    }

    private func snapshotLocked() -> WindowsSpeechResumeSnapshot {
        WindowsSpeechResumeSnapshot(
            phase: phase,
            writtenReply: writtenReply,
            locale: locale,
            selectedVoiceID: selectedVoiceID,
            segments: segments,
            currentSegmentIndex: currentSegmentIndex,
            currentCharacterOffset: currentCharacterOffset,
            lastErrorMessage: lastErrorMessage
        )
    }
}

/// Coordinates segment-by-segment PT-PT speech playback over a `TextToSpeechProvider` and `AudioOutput`
/// with exact pause/resume and failure text preservation.
public actor WindowsResumableSpeechController {
    public let state: WindowsSpeechResumeState
    private let provider: any TextToSpeechProvider
    private let output: any AudioOutput
    // An old output.play can return after resume has already started another segment.
    private var generation: UInt64 = 0
    private var stopping: Task<Void, Never>?

    private func stopOutput() async {
        if let stopping { await stopping.value; return }
        let job = Task { [output] in await output.stop() }
        stopping = job
        await job.value
        stopping = nil
    }

    public init(
        provider: any TextToSpeechProvider,
        output: any AudioOutput,
        state: WindowsSpeechResumeState = WindowsSpeechResumeState()
    ) {
        self.provider = provider
        self.output = output
        self.state = state
    }

    /// Starts speaking `text` in PT-PT from the beginning, stopping cleanly if paused or cancelled.
    public func speak(
        _ text: String,
        locale: String = "pt-PT",
        voiceID: String? = WindowsSapiPortugalPreference.storedID()
    ) async throws {
        generation &+= 1
        let mine = generation
        if state.snapshot().phase == .speaking {
            _ = state.cancel()
            await stopOutput()
        } else if let stopping {
            await stopping.value
        }
        guard mine == generation else { return }
        try Task.checkCancellation()
        _ = try state.begin(text: text, locale: locale, voiceID: voiceID)
        try await speakRemaining(generation: mine, initialSliceOverride: nil)
    }

    /// Pauses current playback and stops the audio output without losing the current segment/offset.
    public func pause(atCharacterOffset offset: Int? = nil) async {
        guard state.snapshot().phase == .speaking else { return }
        generation &+= 1
        _ = state.pause(atCharacterOffset: offset)
        await stopOutput()
    }

    /// Resumes playback from the exact paused segment and character offset.
    public func resume() async throws {
        let resumed = try state.resume()
        generation &+= 1
        let mine = generation
        if let stopping { await stopping.value }
        guard mine == generation else { return }
        try await speakRemaining(generation: mine, initialSliceOverride: (resumed.segment.index, resumed.textFromOffset))
    }

    /// Cancels playback, stops output, and clears resume state.
    public func cancel() async {
        generation &+= 1
        _ = state.cancel()
        await stopOutput()
    }

    private func speakRemaining(generation mine: UInt64, initialSliceOverride: (index: Int, text: String)?) async throws {
        var override = initialSliceOverride
        while mine == generation {
            if Task.isCancelled {
                _ = state.cancel()
                throw CancellationError()
            }
            let snap = state.snapshot()
            guard snap.phase == .speaking, snap.currentSegmentIndex < snap.segments.count else {
                return
            }
            let seg = snap.segments[snap.currentSegmentIndex]
            let textToSpeak: String
            if let ov = override, ov.index == seg.index {
                textToSpeak = ov.text
                override = nil
            } else {
                textToSpeak = seg.text
            }

            do {
                let chunks = provider.synthesize(textToSpeak, voice: snap.selectedVoiceID, locale: snap.locale)
                try await output.play(chunks)
            } catch is CancellationError {
                guard mine == generation else { return }
                if state.snapshot().phase == .speaking {
                    _ = state.cancel()
                }
                return
            } catch {
                guard mine == generation else { return }
                // Preserve written reply when synthesis/output fails.
                if state.snapshot().phase == .speaking {
                    _ = state.recordFailure(error.localizedDescription)
                }
                throw error
            }

            // Re-check phase in case pause() or cancel() occurred while output.play was running.
            guard mine == generation, state.snapshot().phase == .speaking else { return }
            if Task.isCancelled { _ = state.cancel(); throw CancellationError() }
            _ = state.markSegmentCompleted(seg.index)
        }
    }
}
