import Foundation
import LumiereCore
import LumierePlatform

/// Who a microphone still open is left for when whoever listened to it stops.
public enum MicrophoneHandover: Hashable, Sendable {
    /// The open window after the request, whose own microphone is on the way.
    case nextRequest
    /// The answer said with the shortcut held.
    case heldAnswer
}

/// A microphone that can go on for the next one who listens, instead of closing and opening again.
public protocol HandsOverAudioInput: AudioInput {
    /// ``AudioInput/stop()`` for whoever listens now. The microphone itself goes on for `next`, for a moment at most.
    func stop(leavingItFor next: MicrophoneHandover) async
    /// Opens the microphone while the one who will listen gets ready. ``AudioInput/start(_:)`` with the same configuration
    /// follows, and starts from the first sound; ``AudioInput/stop()`` closes it if it never does.
    func openAhead(_ configuration: AudioInputConfiguration) async
}

/// The microphone of the requests, shared by everybody who listens to it in turn: the request, "pare" and the answers
/// while it runs, and the answer held on the shortcut.
///
/// It is one microphone: who listens changes, and the audio goes on. Nobody listening, it stays open only while the next
/// one is announced (``MicrophoneHandover``, ``openAhead(_:)``), for ``HandoverLimits`` at most.
///
/// What it hears goes through the ``MicrophoneTail``, which joins it to the microphone that waits for the name.
public actor SharedMicrophone {
    /// How long the microphone waits for the next one who listens.
    public struct HandoverLimits: Sendable {
        /// The window's own takes 0.2 s; an answer, its recognizer.
        public var handover: Duration = .milliseconds(700)
        /// Opened at the press, while the pill and the recognizer get ready.
        public var ahead: Duration = .seconds(3)
        public init() {}
    }

    private enum Listener { case requests, commands }

    /// The microphone while it is open. Its audio is passed on by one task, off the actor.
    private final class Capture: @unchecked Sendable {
        typealias Output = AsyncThrowingStream<AudioChunk, Error>.Continuation
        let configuration: AudioInputConfiguration
        private let tail: MicrophoneTail
        /// Held while a piece of audio is handed on, so that a change of who listens falls between two pieces.
        private let lock = NSLock()
        private var output: Output?
        private var listener: Listener?
        /// Suspended: nothing it still hears is passed on or kept, and its
        /// end does not touch the tail a newer capture may be using.
        private var isCutOff = false
        /// For "pare", a microphone just opened gives all it hears, at once: nothing is cut or held to follow the one before.
        private var givesItsOwn: Bool
        private var boundary: UInt64 = 0

        init(_ configuration: AudioInputConfiguration, tail: MicrophoneTail, for listener: Listener?, _ output: Output?) {
            self.configuration = configuration
            self.tail = tail
            self.listener = listener
            self.output = output
            givesItsOwn = listener == .commands
        }

        var hasListener: Bool { lock.withLock { listener != nil } }
        func isFor(_ listener: Listener) -> Bool { lock.withLock { self.listener == listener } }

        /// Somebody listens from now on, first to what waited for them.
        func listen(_ listener: Listener, _ output: Output) {
            let cutOff = lock.withLock { () -> Bool in
                guard !isCutOff else { return true }
                // A buffer captured for the preceding listener may still be
                // queued upstream. Apply the same cut to it as to saved audio.
                boundary = tail.handoverBoundary
                tail.opening(.request)
                (self.listener, self.output, givesItsOwn) = (listener, output, false)
                return false
            }
            if cutOff { output.finish() }
        }

        /// Cut off by a suspension: whoever listened is finished, and
        /// whatever still arrives from the device is dropped, not kept.
        func cutOff() {
            let before = lock.withLock { () -> Output? in
                defer { (listener, output, isCutOff) = (nil, nil, true) }
                return output
            }
            before?.finish()
        }

        func stopListening() {
            let before = lock.withLock { () -> Output? in
                defer { (listener, output) = (nil, nil) }
                return output
            }
            before?.finish()
        }

        func pass(_ chunk: AudioChunk) {
            let level = ChunkRMSLevel.level(of: chunk)
            lock.withLock {
                guard !isCutOff else { return }
                // A request's words are taken by whoever reads them; the others' may be the start of the next request.
                let keeps = switch listener {
                case .requests: false
                case .commands: tail.isKept
                case nil: true
                }
                let heard = tail.take(chunk, level: level, from: .request, keeps: keeps, isRead: listener != nil)
                if givesItsOwn { output?.yield(chunk) } else { give(heard) }
            }
        }

        func end(_ failure: (any Error)?) {
            let before = lock.withLock { () -> Output? in
                // Cut off: the tail was forgotten, and may be a newer
                // capture's by now. Nothing is given back.
                guard !isCutOff else { return nil }
                let left = tail.closed(.request)
                if !givesItsOwn { give(left) }
                return output
            }
            before?.finish(throwing: failure)
        }

        /// With the lock held.
        private func give(_ heard: [MicrophoneTail.Heard]) {
            for piece in heard where listener == .requests || piece.microphone == .request {
                if let fresh = piece.since(boundary) { output?.yield(fresh.chunk) }
            }
        }
    }

    private let base: any AudioInput
    private let tail: MicrophoneTail
    private let mayOpen: @Sendable () -> Bool
    private let limits: HandoverLimits
    private let sleep: @Sendable (Duration) async throws -> Void

    private var capture: Capture?
    /// The latest capture, even while it is closing, so a suspension can
    /// cut it off before its end hands anything back.
    private weak var lastCapture: Capture?
    /// Closes a microphone nobody came to listen to.
    private var waiting: Task<Void, Never>?
    private var closing: Task<Void, Never>?
    private var ahead: Task<Void, Never>?
    private var openingCount = 0
    private var isOpening: Bool { openingCount > 0 }
    /// The suspension latch, for the session locking or ending: while it is
    /// set the microphone is closed and stays closed. ``start`` is refused
    /// and ``openAhead(_:)`` opens nothing, whoever asks and however often,
    /// until ``resumeAfterExplicitActivation()``. Unlocking alone, a
    /// handover and a start already on its way change nothing.
    public private(set) var isSuspended = false
    /// Advanced by every ``suspend()``, so work that began before it (a
    /// start, an opening ahead, a wait for the next listener) is recognised
    /// as stale when it comes back from an `await`, even if an explicit
    /// activation has since cleared the latch.
    private var generation: UInt64 = 0
    /// Which opening-ahead and which wait are the current ones, so a stale
    /// one finishing late cannot clear a newer one's place.
    private var aheadGeneration: UInt64 = 0
    private var waitingGeneration: UInt64 = 0

    private static var suspendedError: LumiereError {
        .providerUnavailable("O microfone está suspenso. Ativa-o explicitamente para voltar a ouvir.")
    }

    /// `mayOpen`: whether the person already allowed the microphone. ``openAhead(_:)`` never asks for it.
    public init(
        _ base: any AudioInput, tail: MicrophoneTail, mayOpen: @escaping @Sendable () -> Bool = { true },
        limits: HandoverLimits = HandoverLimits(),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.base = base
        self.tail = tail
        self.mayOpen = mayOpen
        self.limits = limits
        self.sleep = sleep
    }

    /// For the words of a request or of an answer: with what another microphone heard just before.
    public nonisolated var requests: any HandsOverAudioInput { Input(microphone: self, listener: .requests, base: base) }
    /// For "pare" and the answers while a request runs. It hears only what this microphone heard, from its opening on: a word
    /// said before a question is no answer to it. What it hears stays in the ``MicrophoneTail`` for the next request.
    public nonisolated var commands: any HandsOverAudioInput { Input(microphone: self, listener: .commands, base: base) }

    private struct Input: HandsOverAudioInput {
        let microphone: SharedMicrophone
        let listener: Listener
        let base: any AudioInput

        var level: AsyncStream<Float> { base.level }
        func start(_ config: AudioInputConfiguration) async throws -> AsyncThrowingStream<AudioChunk, Error> {
            try await microphone.start(config, for: listener)
        }
        func stop() async { await microphone.stop(listener) }
        func stop(leavingItFor next: MicrophoneHandover) async { await microphone.stop(listener, leavingItFor: next) }
        func openAhead(_ configuration: AudioInputConfiguration) async { await microphone.openAhead(configuration) }
    }

    // MARK: - Who listens

    private func start(_ configuration: AudioInputConfiguration, for listener: Listener) async throws
        -> AsyncThrowingStream<AudioChunk, Error> {
        let beganIn = generation
        guard !isSuspended else { throw Self.suspendedError }
        if let ahead { await ahead.value }
        // Suspended while the opening ahead finished: nothing is reused or
        // opened for this start, which began before the suspension.
        guard !isSuspended, beganIn == generation else { throw Self.suspendedError }
        let (stream, output) = AsyncThrowingStream<AudioChunk, Error>.makeStream(
            bufferingPolicy: .bufferingNewest(MicrophoneTail.piecesWaiting))
        if let capture, !capture.hasListener {
            if capture.configuration == configuration {
                stopWaiting()
                capture.listen(listener, output)
                return stream
            }
            await close(capture)
            guard !isSuspended, beganIn == generation else { throw Self.suspendedError }
        }
        await closing?.value
        guard !isSuspended, beganIn == generation else { throw Self.suspendedError }
        try await open(configuration, for: listener, output, generation: beganIn)
        return stream
    }

    private func open(
        _ configuration: AudioInputConfiguration, for listener: Listener?, _ output: Capture.Output?,
        generation: UInt64
    ) async throws {
        guard !isSuspended, generation == self.generation else { throw Self.suspendedError }
        openingCount += 1
        defer { openingCount -= 1 }
        // One that is open already goes on, and this start fails.
        let joinsTail = capture == nil
        if joinsTail { tail.opening(.request) }
        let chunks: AsyncThrowingStream<AudioChunk, Error>
        do {
            chunks = try await base.start(configuration)
        } catch {
            if joinsTail, capture == nil { tail.closed(.request) }
            throw error
        }
        // Suspended while the device was opening: what just opened is not
        // handed to anybody. It is closed again, unless a newer explicit
        // activation has a capture of its own by now, which is not this
        // opening's to close.
        guard !isSuspended, generation == self.generation else {
            if capture == nil {
                await base.stop()
                if joinsTail { tail.closed(.request) }
            }
            throw Self.suspendedError
        }
        let capture = Capture(configuration, tail: tail, for: listener, output)
        self.capture = capture
        lastCapture = capture
        Task { [weak self, tail] in
            var failure: (any Error)?
            do {
                for try await chunk in chunks {
                    capture.pass(chunk)
                    if !capture.hasListener, tail.goesOn(with: .wake) { await self?.gaveUp(on: capture) }
                }
            } catch {
                failure = error
            }
            capture.end(failure)
            await self?.ended(capture)
        }
    }

    private func stop(_ listener: Listener) async {
        guard let capture else {
            // Nothing opened here: one that is still opening, for whoever asks.
            if ahead == nil { await base.stop() }
            return
        }
        // Suspended, it closes whoever listens: nothing is left open.
        if isSuspended { capture.cutOff(); return await close(capture) }
        // Somebody else listens by now.
        guard !capture.hasListener || capture.isFor(listener) else { return }
        await close(capture)
    }

    private func stop(_ listener: Listener, leavingItFor next: MicrophoneHandover) async {
        // A handover never leaves a suspended microphone open for the next one.
        if isSuspended {
            if let capture { capture.cutOff(); await close(capture) }
            return
        }
        guard let capture, capture.isFor(listener) else { return await stop(listener) }
        // For the open window only with one to come, and never through a reply: what is heard then is the reply.
        if next == .nextRequest, !tail.isKept || tail.isHearingTheAssistant { return await close(capture) }
        capture.stopListening()
        wait(limits.handover, for: capture)
    }

    // MARK: - Open, with nobody listening yet

    public func openAhead(_ configuration: AudioInputConfiguration) async {
        guard !isSuspended, mayOpen(), ahead == nil, !isOpening else { return }
        let beganIn = generation
        if let capture {
            // Left open a moment ago: the same one goes on.
            if !capture.hasListener, capture.configuration == configuration { wait(limits.ahead, for: capture) }
            return
        }
        aheadGeneration &+= 1
        let mine = aheadGeneration
        let task = Task { [closing] in
            await closing?.value
            // Suspended while a closing finished: nothing opens ahead.
            if !isSuspended, beganIn == generation {
                // The one who will listen opens it again, and says why it does not open.
                try? await open(configuration, for: nil, nil, generation: beganIn)
                // And suspended while it opened, it was closed again in
                // `open`, and is not waited for here.
                if !isSuspended, beganIn == generation, let capture, !capture.hasListener {
                    wait(limits.ahead, for: capture)
                }
            }
            if mine == aheadGeneration { ahead = nil }
        }
        ahead = task
        await task.value
    }

    // MARK: - Suspended, until an explicit activation

    /// Ends the microphone and latches it shut, for the session locking or
    /// ending: whoever listens is cut off, an opening ahead and a wait for
    /// the next listener are cancelled, the device is closed whoever it was
    /// open for (and stopped even with nothing open here, in case one is
    /// still opening), and what the ``MicrophoneTail`` kept is forgotten.
    /// Starts are refused and nothing opens ahead until
    /// ``resumeAfterExplicitActivation()``, so unlocking alone never
    /// reopens the microphone. Idempotent.
    public func suspend() async {
        isSuspended = true
        generation &+= 1
        stopWaiting()
        aheadGeneration &+= 1
        let aheadTask = ahead
        ahead = nil
        aheadTask?.cancel()
        lastCapture?.cutOff()
        var stoppedDevice = aheadTask != nil
        if let capture {
            await close(capture)
            stoppedDevice = true
        }
        // An opening ahead that was already on its way: cancelling it is
        // not enough if the device ignores cancellation, so wait for it;
        // its own guard closes whatever it opened.
        if let aheadTask { await aheadTask.value }
        if let capture {
            // Opened while the suspension was on its way, by a start that
            // began before it. An explicit activation since then has a
            // capture of its own, which is not this suspension's to close.
            if isSuspended {
                capture.cutOff()
                await close(capture)
            }
        } else if isSuspended, !stoppedDevice {
            // Nothing open here and nothing was closed: still stop the
            // device, in case a start is opening it or an orphan outlived
            // its session.
            await base.stop()
        }
        if isSuspended { tail.forgetAll() }
    }

    /// Lets a later explicit start open the microphone again, after the
    /// person explicitly activates it. It only clears the latch: it opens
    /// nothing, restarts no wait and hands back nothing that was heard
    /// before the suspension.
    public func resumeAfterExplicitActivation() {
        isSuspended = false
    }

    /// Closes a microphone that nobody listens to: the request will not come after all.
    /// Suspended, it closes whoever listens, and opens nothing.
    public func closeIfUnused() async {
        if let ahead { await ahead.value }
        guard let capture, isSuspended || !capture.hasListener else { return }
        if isSuspended { capture.cutOff() }
        await close(capture)
    }

    /// Closes it whoever listens: a capture that outlived its session would keep the next one from opening.
    /// Suspended, even one left open for the next one closes.
    public func closeOrphan() async {
        if let ahead { await ahead.value }
        guard let capture else {
            let task = Task { [base] in await base.stop() }
            closing = task
            return await task.value
        }
        // Left open for the next one, which is coming, unless suspended.
        if capture.hasListener || isSuspended {
            if isSuspended { capture.cutOff() }
            await close(capture)
        }
    }

    private func wait(_ limit: Duration, for capture: Capture) {
        // A suspended microphone is not left open for anybody.
        guard !isSuspended else { return }
        waiting?.cancel()
        waitingGeneration &+= 1
        let mine = waitingGeneration
        waiting = Task { [weak self, sleep] in
            guard (try? await sleep(limit)) != nil, !Task.isCancelled else { return }
            await self?.gaveUp(on: capture, waitingGeneration: mine)
        }
    }

    private func gaveUp(on capture: Capture, waitingGeneration: UInt64) async {
        guard waitingGeneration == self.waitingGeneration else { return }
        await gaveUp(on: capture)
    }

    private func gaveUp(on capture: Capture) async {
        guard self.capture === capture, isSuspended || !capture.hasListener else { return }
        if isSuspended { capture.cutOff() }
        await close(capture)
    }

    private func stopWaiting() {
        waitingGeneration &+= 1
        waiting?.cancel()
        waiting = nil
    }

    private func close(_ capture: Capture) async {
        guard self.capture === capture else { return }
        self.capture = nil
        stopWaiting()
        let task = Task { [base] in await base.stop() }
        closing = task
        await task.value
    }

    /// It ended by itself: the device went away.
    private func ended(_ capture: Capture) {
        guard self.capture === capture else { return }
        self.capture = nil
        stopWaiting()
    }
}
