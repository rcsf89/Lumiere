import Foundation
import LumiereCore

/// Everything needed to start one `claude` process. Equal launches can share a warm process.
public struct ClaudeCodeLaunch: Hashable, Sendable {
    public var executable: URL
    public var arguments: [String]
    public var environment: [String: String]
    public var workingDirectory: URL

    public init(executable: URL, arguments: [String], environment: [String: String], workingDirectory: URL) {
        self.executable = executable
        self.arguments = arguments
        self.environment = environment
        self.workingDirectory = workingDirectory
    }
}

/// One running `claude` process: its standard output as lines and a way to write lines to its standard input.
///
/// A handle has one reader: `lines` is consumed by the single generation that uses the process.
public protocol ClaudeCodeProcessHandle: AnyObject, Sendable {
    /// Process identifier, for diagnostics and memory measurement.
    var processIdentifier: Int32 { get }
    /// Whether the process has not exited yet.
    var isRunning: Bool { get }
    /// Standard output split into lines (without the newline); finishes when the output closes.
    var lines: AsyncStream<String> { get }
    /// A closed, body-free failure of the output framing/budget, if known.
    /// Check before treating a queued result line or EOF as successful.
    var outputFailure: GenerationCutOff? { get }
    /// Writes `line` and a newline to standard input. Throws when the process can no longer read it.
    func send(_ line: String) throws
    /// Closes standard input and stops the process. Safe to call more than once.
    func terminate()
}

public extension ClaudeCodeProcessHandle {
    var outputFailure: GenerationCutOff? { nil }
}

/// Starts `claude` processes. Tests inject a fake one; the app uses ``FoundationClaudeCodeLauncher``.
public protocol ClaudeCodeLauncher: Sendable {
    func launch(_ launch: ClaudeCodeLaunch) throws -> any ClaudeCodeProcessHandle
}

/// Runs a short command to completion (`claude auth status`, the login shell's `command -v claude`).
public protocol ClaudeCodeCommandRunner: Sendable {
    /// Exit status and standard output, or nil when it could not start or did not finish within `timeout`.
    func run(
        executable: URL, arguments: [String], environment: [String: String], timeout: Duration
    ) async -> (status: Int32, output: Data)?
}

// MARK: - Foundation implementation

/// Starts processes with Foundation's `Process`.
///
/// Writing to a pipe whose reader has exited raises `SIGPIPE`, whose default action ends the whole app (measured:
/// exit 141). The first launch therefore sets `SIGPIPE` to be ignored, so a dead `claude` turns into a thrown write
/// error instead. POSIX symbols come from Foundation on every supported platform.
public struct FoundationClaudeCodeLauncher: ClaudeCodeLauncher, ClaudeCodeCommandRunner {
    public init() {}

    public func launch(_ launch: ClaudeCodeLaunch) throws -> any ClaudeCodeProcessHandle {
        Self.ignoreBrokenPipe()
        return try FoundationClaudeCodeProcess(launch)
    }

    public func run(
        executable: URL, arguments: [String], environment: [String: String], timeout: Duration
    ) async -> (status: Int32, output: Data)? {
        Self.ignoreBrokenPipe()
        let clock = ContinuousClock()
        guard timeout > .zero, !Task.isCancelled else { return nil }
        let deadline = clock.now.advanced(by: timeout)
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let output = Pipe()
        process.standardOutput = output
        let collected = ShortCommandOutputCollector()
        // Only lifecycle receipts are queued, never the child output itself.
        let events = AsyncStream<ShortCommandEvent>.makeStream()
        let received: @Sendable (Data) -> Void = { data in
            if collected.append(data) == .overflow { events.continuation.yield(.failed) }
        }
        let ended: @Sendable (Bool) -> Void = { eof in
            if eof {
                if collected.finish() { events.continuation.yield(.outputEnded) }
            } else if collected.abort() {
                events.continuation.yield(.failed)
            }
        }
#if os(Linux)
        let reader = PipeReader(output, shouldContinue: { collected.isOpen }, onEnd: { end in
            ended(end == .eof)
        }, receive: received)
#else
        let readHandle = output.fileHandleForReading
        readHandle.readabilityHandler = { handle in
            guard collected.isOpen else { handle.readabilityHandler = nil; return }
            do {
                guard let data = try handle.read(upToCount: 65_536), !data.isEmpty else {
                    handle.readabilityHandler = nil
                    ended(true)
                    return
                }
                received(data)
                if !collected.isOpen { handle.readabilityHandler = nil }
            } catch {
                handle.readabilityHandler = nil
                ended(false)
            }
        }
#endif
        process.terminationHandler = { finished in
            events.continuation.yield(.exited(finished.terminationStatus))
        }
        // The same absolute deadline covers process exit AND a complete EOF.
        // Another process may inherit stdout; never readToEnd after exit, or
        // regard a momentarily empty pipe as proof that its JSON is complete.
        let timer = Task {
            do { try await clock.sleep(until: deadline) } catch { return }
            events.continuation.yield(.failed)
        }
        var started = false
        var succeeded = false
        defer {
            timer.cancel()
            events.continuation.finish()
            if !succeeded { _ = collected.abort() }
#if os(Linux)
            reader.abandon()
#else
            readHandle.readabilityHandler = nil
            // No wait for a callback/descendant to release the pipe. Close
            // just our read handle away from this command's completion.
            Task.detached { try? readHandle.close() }
#endif
            if started, !succeeded { stop(process) }
        }

        return await withTaskCancellationHandler {
            guard !Task.isCancelled, clock.now < deadline else { return nil }
            do { try start(process); started = true } catch { return nil }
            var exit: Int32?
            var eof = false
            for await event in events.stream {
                guard !Task.isCancelled, clock.now < deadline else { return nil }
                switch event {
                case let .exited(status): exit = status
                case .outputEnded: eof = true
                case .failed: return nil
                }
                if let exit, eof, let data = collected.completedData {
                    succeeded = true
                    return (exit, data)
                }
            }
            return nil
        } onCancel: {
            events.continuation.yield(.failed)
        }
    }

    private static let brokenPipeIgnored: Bool = {
#if !os(Windows)
        // Windows has no SIGPIPE: the write itself fails.
        signal(SIGPIPE, SIG_IGN)
#endif
        return true
    }()

    static func ignoreBrokenPipe() { _ = brokenPipeIgnored }
}

#if os(Linux)
private let startLock = NSLock()
#endif

/// Starts `process` so that it can be stopped later.
private func start(_ process: Process) throws {
#if os(Linux)
    // Swift tasks run on libdispatch threads, which block nearly every signal, and a child inherits the mask of the
    // thread that starts it: SIGTERM would stay pending forever, and `claude` would not hear of its own children
    // ending (SIGCHLD). macOS starts children with a clean mask.
    //
    // One at a time: corelibs-foundation lists the descriptors a child must close before starting it, so a child
    // started meanwhile could keep the socket that tells the end of the other one, and hide it.
    startLock.lock()
    defer { startLock.unlock() }
    var none = sigset_t()
    var previous = sigset_t()
    sigemptyset(&none)
    pthread_sigmask(SIG_SETMASK, &none, &previous)
    defer { pthread_sigmask(SIG_SETMASK, &previous, nil) }
#endif
    try process.run()
}

/// Asks `process` to stop and, if it is still there a second later, ends it without asking.
private func stop(_ process: Process) {
    guard process.isRunning else { return }
    process.terminate()
#if !os(Windows)
    // On Windows `terminate` is TerminateProcess, which already does not ask.
    Task.detached {
        try? await Task.sleep(for: .seconds(1))
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }
#endif
}

private enum ShortCommandEvent: Sendable {
    case exited(Int32)
    case outputEnded
    case failed
}

/// Short auth/discovery commands return tiny metadata, not model output.
/// No partial result is exposed on overflow or a failed/abandoned read.
final class ShortCommandOutputCollector: @unchecked Sendable {
    enum Admission: Equatable { case admitted, overflow, ignored }
    static let maximumResponseBytes = 1_048_576
    private enum State { case open, complete, failed }
    private let lock = NSLock()
    private let limit: Int
    private var state: State = .open
    private var buffer = Data()

    init(limit: Int = maximumResponseBytes) { self.limit = min(Self.maximumResponseBytes, max(0, limit)) }

    var isOpen: Bool { lock.withLock { state == .open } }

    func append(_ data: Data) -> Admission {
        lock.withLock {
            guard state == .open else { return .ignored }
            guard limit > 0, buffer.count <= limit, data.count <= limit - buffer.count else {
                buffer.removeAll()
                state = .failed
                return .overflow
            }
            buffer.append(data) // admitted before the copy
            return .admitted
        }
    }

    /// The caller observed true EOF, not a drain or a read failure.
    func finish() -> Bool {
        lock.withLock {
            guard state == .open else { return false }
            state = .complete
            return true
        }
    }

    @discardableResult
    func abort() -> Bool {
        lock.withLock {
            guard state != .failed else { return false }
            buffer.removeAll()
            state = .failed
            return true
        }
    }

    var completedData: Data? { lock.withLock { state == .complete ? buffer : nil } }
}

#if os(Linux)
/// Reads a pipe on a thread of its own, in place of `FileHandle.readabilityHandler`.
///
/// Linux only. There the handler is a libdispatch source over epoll, and the end of a pipe (`EPOLLHUP`, which every
/// child exit causes) can crash the whole process: `_dispatch_event_merge_fd` hands the source to its queue and keeps
/// using its `dispatch_muxnote_s`, while the queue's thread unregisters the source and frees that same muxnote
/// (`event_epoll.c`, still so in Swift 6.4.4). Without a source on the pipe there is nothing to race with.
private final class PipeReader: @unchecked Sendable {
    private enum Phase { case following, draining, abandoned }
    enum End { case eof, drained, abandoned, failed }
    private static let pollMilliseconds: Int32 = 100

    private let lock = NSLock()
    private var phase = Phase.following

    /// Generation keeps its historical empty-Data end signal. A short
    /// command may instead require explicit EOF and distinguish read failure.
    init(_ pipe: Pipe, shouldContinue: @escaping @Sendable () -> Bool = { true },
         onEnd: (@Sendable (End) -> Void)? = nil,
         receive: @escaping @Sendable (Data) -> Void) {
        Thread.detachNewThread { [self] in
            let end = follow(pipe.fileHandleForReading.fileDescriptor, shouldContinue, receive)
            // Closed here, and not when the last owner of the pipe goes: this thread is the only one that reads it.
            try? pipe.fileHandleForReading.close()
            if let onEnd { onEnd(end) }
            else { receive(Data()) }
        }
    }

    /// The child exited: take what the pipe still holds and end, even if another process has the writing end.
    func drain() { lock.withLock { if phase == .following { phase = .draining } } }

    /// Nobody wants the output any more: end without reading the rest.
    func abandon() { lock.withLock { phase = .abandoned } }

    private func follow(_ descriptor: Int32, _ shouldContinue: () -> Bool, _ receive: (Data) -> Void) -> End {
        let size = 65_536
        var buffer = [UInt8](repeating: 0, count: size)
        while true {
            // Read before polling: bytes written before the child exited are then always seen.
            let phase = lock.withLock { self.phase }
            if phase == .abandoned || !shouldContinue() { return .abandoned }
            var entry = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&entry, 1, phase == .draining ? 0 : Self.pollMilliseconds)
            if ready == 0 {
                if phase == .draining { return .drained }
                continue
            }
            if ready < 0 {
                if errno == EINTR { continue }
                return .failed
            }
            let count = read(descriptor, &buffer, size)
            if count < 0 {
                if errno == EINTR { continue }
                return .failed
            }
            guard count > 0 else { return .eof }
            receive(Data(buffer[..<count]))
        }
    }
}
#endif

/// A `claude` process started with Foundation's `Process`, its standard error discarded.
final class FoundationClaudeCodeProcess: ClaudeCodeProcessHandle, @unchecked Sendable {
    let lines: AsyncStream<String>
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let continuation: AsyncStream<String>.Continuation
    private let lock = NSLock()
    private var framer: ClaudeProcessOutputFramer
    private var failure: GenerationCutOff?
    private var terminated = false
    private var finished = false
#if os(Linux)
    private var reader: PipeReader?
#endif

    init(_ launch: ClaudeCodeLaunch, outputLimits: ClaudeProcessOutputLimits = .standard) throws {
        framer = ClaudeProcessOutputFramer(limits: outputLimits)
        process.executableURL = launch.executable
        process.arguments = launch.arguments
        process.environment = launch.environment
        process.currentDirectoryURL = launch.workingDirectory
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        let (stream, continuation) = AsyncStream<String>.makeStream(bufferingPolicy: .unbounded)
        lines = stream
        self.continuation = continuation
#if os(Linux)
        let reader = PipeReader(output) { [weak self] data in self?.receive(data) }
        self.reader = reader
        // Another child can inherit the writing end, so the end of the output may never come: exit is enough.
        process.terminationHandler = { _ in reader.drain() }
#else
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            self?.readAvailable(from: handle)
        }
#endif
        try start(process)
    }

    var processIdentifier: Int32 { process.processIdentifier }
    var isRunning: Bool { process.isRunning }
    var outputFailure: GenerationCutOff? { lock.withLock { failure } }

    func send(_ line: String) throws {
        let state = lock.withLock { (terminated, failure) }
        if let failure = state.1 { throw failure }
        guard !state.0, process.isRunning else { throw ClaudeCodeError.processEnded }
        do {
            try input.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8))
        } catch {
            throw ClaudeCodeError.processEnded
        }
    }

    func terminate() {
        let first = lock.withLock { () -> Bool in
            defer { terminated = true }
            return !terminated
        }
        guard first else { return }
        try? input.fileHandleForWriting.close()
        stop(process)
    }

    deinit {
        terminate()
#if os(Linux)
        reader?.abandon()
#endif
    }

#if os(Linux)
    private func receive(_ data: Data) {
        let overflow = lock.withLock {
            guard !finished else { return false }
            return admitOutput(data, from: output.fileHandleForReading)
        }
        if overflow {
            // The Linux reader owns this descriptor; abandon it so no
            // inherited writer can keep the failed pipe alive.
            reader?.abandon()
            terminate()
        }
    }
#else
    private func readAvailable(from handle: FileHandle) {
        let overflow = lock.withLock {
            guard !finished else { return false }
            return admitOutput(handle.availableData, from: handle)
        }
        if overflow { terminate() }
    }
#endif

    /// The lock is already held by the caller; a returned overflow is stopped
    /// outside this lock. No record from a rejected callback is published.
    private func admitOutput(_ data: Data, from handle: FileHandle) -> Bool {
        do {
            let lines = try data.isEmpty ? framer.finish() : framer.feed(data)
            for line in lines { continuation.yield(line) }
            if data.isEmpty {
                finished = true
                handle.readabilityHandler = nil
                continuation.finish()
            }
            return false
        } catch {
            failure = ClaudeProcessOutputLimits.exceeded
            finished = true
            handle.readabilityHandler = nil
            // Finish without synthesizing a JSON record. The generator sees
            // outputFailure before committing a queued result or normal EOF.
            continuation.finish()
            return true
        }
    }
}
