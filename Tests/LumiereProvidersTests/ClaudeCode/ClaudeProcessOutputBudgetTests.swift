import Foundation
import Testing
import LumiereCore
@testable import LumiereProviders

@Suite("Bounded Claude process JSONL", .timeLimit(.minutes(1)))
struct ClaudeProcessOutputBudgetTests {
    private static let cut = GenerationCutOff(cause: .responseCapacityExceeded)

    @Test func fragmentedUTF8EmptyLineAndUndelimitedFinalRecordArriveExactlyInOrder() throws {
        let wire = Data("olá\n\nlast".utf8)
        var framer = ClaudeProcessOutputFramer(limits: .init(wireBytes: wire.count, callbacks: wire.count, lines: 3, lineBytes: 4))
        var lines: [String] = []
        for byte in wire { lines += try framer.feed(Data([byte])) }
        lines += try framer.finish()
        #expect(lines == ["olá", "", "last"])
    }

    @Test func oversizedUnfinishedRecordCannotBeRecoveredOrEmittedAtEOF() throws {
        var framer = ClaudeProcessOutputFramer(limits: .init(wireBytes: 16, lines: 4, lineBytes: 3))
        #expect(try framer.feed(Data("abc".utf8)).isEmpty)
        #expect(throws: Self.cut) { try framer.feed(Data("d\n".utf8)) }
        #expect(throws: Self.cut) { try framer.feed(Data("ok\n".utf8)) }
        #expect(throws: Self.cut) { try framer.finish() }
    }

    @Test func aResultEarlierInRejectedCallbackCannotEscapeItsBatch() throws {
        // The rejected callback includes an ostensibly valid result and an
        // overlong record. No returned batch can be mistaken for success.
        let result = ClaudeLines.success
        var framer = ClaudeProcessOutputFramer(limits: .init(wireBytes: 4_096, lines: 4,
                                                            lineBytes: result.utf8.count))
        let wire = Data((result + "\n" + String(repeating: "x", count: result.utf8.count + 1)).utf8)
        #expect(throws: Self.cut) { try framer.feed(wire) }
        #expect(throws: Self.cut) { try framer.finish() }
    }

    @Test func cumulativeByteLineAndCallbackLimitsIncludeNoiseAndEmptyRecords() throws {
        var bytes = ClaudeProcessOutputFramer(limits: .init(wireBytes: 4))
        #expect(try bytes.feed(Data("a\n".utf8)) == ["a"])
        #expect(try bytes.feed(Data("b\n".utf8)) == ["b"])
        #expect(throws: Self.cut) { try bytes.feed(Data([0x0A])) }

        var lines = ClaudeProcessOutputFramer(limits: .init(lines: 2))
        #expect(try lines.feed(Data("\n\n".utf8)) == ["", ""])
        #expect(throws: Self.cut) { try lines.feed(Data("next\n".utf8)) }

        var callbacks = ClaudeProcessOutputFramer(limits: .init(callbacks: 2))
        #expect(try callbacks.feed(Data()).isEmpty)
        #expect(try callbacks.feed(Data()).isEmpty)
        #expect(throws: Self.cut) { try callbacks.feed(Data()) }

        var invalid = ClaudeProcessOutputFramer(limits: .init(lineBytes: 0))
        #expect(throws: Self.cut) { try invalid.feed(Data()) }
    }

    private static func generator(launcher: any ClaudeCodeLauncher,
                                  limits: ClaudeProcessOutputLimits = .standard) -> (ClaudeCodeGenerator, ClaudeCodeProcessPool) {
        var configuration = ClaudeCodeGenerator.Configuration(executable: URL(fileURLWithPath: "/synthetic/claude"))
        configuration.outputLimits = limits
        // Deliberately enable the existing warm-spare policy to verify excess
        // suppresses it, rather than passing only because Windows disables it.
        let pool = ClaudeCodeProcessPool(launcher: launcher, keepsWarm: true)
        return (ClaudeCodeGenerator(configuration: configuration, isRiskAccepted: { true },
                                    pool: pool, environment: [:], workingDirectory: URL(fileURLWithPath: "/synthetic")), pool)
    }

    private static let request = GenerationRequest(messages: [.init(role: .user, content: [.text("synthetic")])])

    @Test func injectedOversizedLineNeverCommitsResultOrOpensWarmSpare() async {
        let accepted = ClaudeLines.delta("A")
        let over = String(repeating: "x", count: accepted.utf8.count + 1)
        let launcher = FakeClaudeLauncher([.respond([accepted, over, ClaudeLines.success])])
        let (generator, pool) = Self.generator(launcher: launcher, limits: .init(lineBytes: accepted.utf8.count))
        var seen: [GenerationEvent] = []
        do {
            for try await event in generator.generate(Self.request) { seen.append(event) }
            Issue.record("Overflow became a successful response")
        } catch { #expect((error as? GenerationCutOff) == Self.cut) }
        #expect(seen == [.textDelta("A")])
        #expect(launcher.processes.count == 1)
        #expect(launcher.processes.first?.sent.count == 1)
        #expect(launcher.running.isEmpty)
        #expect(await pool.spareProcessIdentifier == nil)
    }

    @Test func outputFailureAlreadyKnownRejectsQueuedResultAndSuppressesAnotherLaunch() async {
        let launcher = OverflowHandleLauncher()
        let (generator, pool) = Self.generator(launcher: launcher)
        var seen: [GenerationEvent] = []
        do {
            for try await event in generator.generate(Self.request) { seen.append(event) }
            Issue.record("Queued result escaped a known pipe failure")
        } catch { #expect((error as? GenerationCutOff) == Self.cut) }
        #expect(seen.isEmpty)
        #expect(launcher.count == 1)
        #expect(launcher.handle.sendCount == 1)
        #expect(!launcher.handle.isRunning)
        #expect(await pool.spareProcessIdentifier == nil)
    }

    @Test(arguments: [
        #"{"type":"result"}"#,
        #"{"type":"result","is_error":null}"#,
        #"{"type":"result","is_error":0}"#,
        #"{"type":"result","is_error":1}"#,
        #"{"type":"result","is_error":"false"}"#,
        #"{"type":"result","is_error":false,"subtype":"error_during_execution"}"#,
        #"{"type":"result","is_error":false,"subtype":"unknown"}"#,
        #"{"type":"result","is_error":false,"subtype":null}"#,
        #"{"type":"result","is_error":false,"subtype":0}"#,
    ])
    func malformedTerminalNeverCommitsOrReopensSpare(_ result: String) async {
        let launcher = FakeClaudeLauncher([.respond([ClaudeLines.delta("press cmd+n\n"), result])])
        let (generator, pool) = Self.generator(launcher: launcher)
        var seen: [GenerationEvent] = []
        do {
            for try await event in generator.generate(Self.request) { seen.append(event) }
            Issue.record("Malformed terminal became a successful response")
        } catch {
            let cut = error as? GenerationCutOff
            #expect(cut?.cause == .malformedTerminal)
            #expect(cut?.precludesAutomaticRetry == true)
        }
        // Text may stream immediately; no generation-finished event is issued,
        // so the Windows commit barrier cannot authorize its proposed action.
        #expect(seen == [.textDelta("press cmd+n\n")])
        #expect(launcher.processes.count == 1)
        #expect(launcher.running.isEmpty)
        #expect(await pool.spareProcessIdentifier == nil)
    }

    @Test(arguments: [
        #"{"type":"result","subtype":"success","is_error":false}"#,
        #"{"type":"result","is_error":false,"usage":{"input_tokens":1,"output_tokens":2}}"#,
    ])
    func explicitSuccessfulTerminalMakesOneExactFinishedEvent(_ result: String) async throws {
        let launcher = FakeClaudeLauncher([.respond([ClaudeLines.delta("Olá"), result])])
        let (generator, pool) = Self.generator(launcher: launcher)
        var seen: [GenerationEvent] = []
        for try await event in generator.generate(Self.request) { seen.append(event) }
        #expect(seen.count == 2)
        #expect(seen.first == .textDelta("Olá"))
        if case .finished? = seen.last {} else { Issue.record("Missing validated terminal") }
        // The existing successful-generation spare policy is not changed.
        #expect(launcher.processes.first?.sent.count == 1)
        await pool.closeAll()
    }

    @Test func explicitErrorStillUsesExistingClosedErrorMapping() async {
        let result = #"{"type":"result","subtype":"error_during_execution","is_error":true,"api_error_status":429}"#
        let launcher = FakeClaudeLauncher([.respond([result])])
        let (generator, pool) = Self.generator(launcher: launcher)
        do {
            for try await _ in generator.generate(Self.request) { Issue.record("Error emitted an event") }
            Issue.record("Explicit error became success")
        } catch { #expect((error as? ClaudeCodeError) == .usageLimitReached) }
        #expect(launcher.processes.count == 1)
        #expect(await pool.spareProcessIdentifier == nil)
    }

    @Test func alreadyCancelledGeneratorCannotStartAnyProcess() async {
        let launcher = FakeClaudeLauncher([.respond(ClaudeLines.hello())])
        let (generator, pool) = Self.generator(launcher: launcher)
        let stream = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return generator.generate(Self.request)
        }.value
        do {
            for try await _ in stream {}
            Issue.record("Pre-cancelled generation unexpectedly succeeded")
        } catch { #expect((error as? LumiereError) == .cancelled) }
        #expect(launcher.processes.isEmpty)
        #expect(await pool.spareProcessIdentifier == nil)
    }

    #if !os(Windows)
    @Test func syntheticPipeRejectsExcessBeforeAnyConsumerAndReleasesHandle() async throws {
        // A fixture shell only emits deterministic ASCII; it never runs the
        // installed Claude CLI, reads a credential, or makes any network call.
        let shell = URL(fileURLWithPath: "/bin/sh")
        let handle = try FoundationClaudeCodeProcess(
            .init(executable: shell, arguments: ["-c", "read -r request; printf 'ok\\n123456789\\nlate\\n'; exit 0"],
                  environment: ["PATH": "/usr/bin:/bin"], workingDirectory: FileManager.default.temporaryDirectory),
            outputLimits: .init(wireBytes: 64, callbacks: 16, lines: 4, lineBytes: 4))
        defer { handle.terminate() }
        try handle.send("fixture")
        // Deliberately do not consume the output stream until the pipe reader
        // has observed the overflow. The deadline only detects a broken test.
        let deadline = ContinuousClock.now.advanced(by: .seconds(20))
        while handle.outputFailure == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(handle.outputFailure == Self.cut)
        var received: [String] = []
        for await line in handle.lines { received.append(line) }
        // "ok" may have arrived in an earlier callback or in the rejected one;
        // the excess and anything after it can never be published.
        #expect(received == [] || received == ["ok"])
        #expect(throws: Self.cut) { try handle.send("late request") }
    }
    #endif
}

/// Failure is intentionally set after sending, with an already queued valid
/// result. The generator must check the handle, not merely decode the queue.
private final class OverflowHandle: ClaudeCodeProcessHandle, @unchecked Sendable {
    let processIdentifier: Int32 = 77
    private let lock = NSLock()
    private var running = true
    private var failure: GenerationCutOff?
    private var sends = 0
    private let output = AsyncStream<String>.makeStream()
    var lines: AsyncStream<String> { output.stream }
    var isRunning: Bool { lock.withLock { running } }
    var sendCount: Int { lock.withLock { sends } }
    var outputFailure: GenerationCutOff? { lock.withLock { failure } }

    func send(_ line: String) throws {
        lock.withLock {
            sends += 1
            output.continuation.yield(ClaudeLines.delta("uncommitted"))
            output.continuation.yield(ClaudeLines.success)
            failure = GenerationCutOff(cause: .responseCapacityExceeded)
        }
        output.continuation.finish()
    }

    func terminate() {
        lock.withLock { running = false }
        output.continuation.finish()
    }
}

private final class OverflowHandleLauncher: ClaudeCodeLauncher, @unchecked Sendable {
    let handle = OverflowHandle()
    private let lock = NSLock()
    private var launches = 0
    var count: Int { lock.withLock { launches } }
    func launch(_ launch: ClaudeCodeLaunch) throws -> any ClaudeCodeProcessHandle {
        lock.withLock { launches += 1 }
        return handle
    }
}
