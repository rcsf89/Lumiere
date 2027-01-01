import Foundation
import Testing
import LumiereCore
import LumiereProviders
import LumiereRuntime
@testable import LumiereWindows

/// Synthetic process handles only: no installed Claude, shell, login, filesystem or network.
@Suite("Windows Claude process lifetime")
struct WindowsClaudeSessionBoundaryTests {
    private func launch() -> ClaudeCodeLaunch {
        ClaudeCodeLaunch(executable: URL(fileURLWithPath: "fixture.exe"), arguments: ["--system-prompt", "fixture-context"],
                         environment: [:], workingDirectory: URL(fileURLWithPath: "fixture-directory"))
    }

    @Test func localOnlyDoesNotStartASubprocessEvenWhenTheBoundaryIsActive() async {
        let boundary = WindowsSessionBoundary(generation: 1)
        let launcher = FixtureClaudeLauncher()
        let pool = boundary.claudePool(policy: .localOnly, launcher: launcher)
        #expect(boundary.activate(vision: true))
        await pool.prepare(launch())
        do {
            _ = try await pool.checkout(launch())
            Issue.record("Local-only mode created a Claude process")
        } catch { #expect(error is CancellationError) }
        #expect(launcher.launchCount == 0)
    }

    @Test func switchingFromConfiguredToLocalRevokesTheOldHandleAndNeverRewarmsIt() async throws {
        let previous = WindowsSessionBoundary(generation: 7)
        let launcher = FixtureClaudeLauncher()
        let pool = previous.claudePool(policy: .configured, launcher: launcher)
        #expect(previous.activate(vision: false))
        await pool.prepare(launch())
        #expect(launcher.launchCount == 0, "Windows must not prewarm remote processes")
        let (handle, warm) = try await pool.checkout(launch())
        #expect(!warm)
        #expect(launcher.launchCount == 1)
        try handle.send("synthetic permitted message")
        #expect(launcher.process.sentCount == 1)
        previous.revoke()
        let local = WindowsSessionBoundary(generation: 8)
        #expect(local.activate(vision: false))
        #expect(!launcher.process.isRunning)
        #expect(!handle.isRunning)
        #expect(throws: CancellationError.self) { try handle.send("synthetic revoked message") }
        #expect(launcher.process.sentCount == 1)
        for await _ in handle.lines { Issue.record("A revoked handle delivered a model line") }

        // A late completion of the former coordinator does not reopen a warm remote process.
        await pool.finished(handle, launch: launch())
        #expect(await pool.spareProcessIdentifier == nil)
        #expect(!(await pool.prepareLast { _ in true }))
        do {
            _ = try await pool.checkout(launch())
            Issue.record("Old configured session launched after localOnly took over")
        } catch { #expect(error is CancellationError) }
        #expect(launcher.launchCount == 1)
    }

    @Test func typedOutputCapacityFailureSurvivesWindowsBoundaryWrapper() async throws {
        let boundary = WindowsSessionBoundary(generation: 1)
        let launcher = FixtureClaudeLauncher()
        let pool = boundary.claudePool(policy: .configured, launcher: launcher)
        #expect(boundary.activate(vision: false))
        let (handle, _) = try await pool.checkout(launch())
        let failure = GenerationCutOff(cause: .responseCapacityExceeded)
        launcher.process.markOutputFailure(failure)
        #expect(handle.outputFailure == failure)
        await pool.finished(handle, launch: launch(), reopen: false)
        #expect(launcher.launchCount == 1)
        #expect(!launcher.process.isRunning)
    }

    @Test func launchThatReturnsAfterRevocationIsTerminatedAndNeverReturned() async {
        let boundary = WindowsSessionBoundary(generation: 1)
        let launcher = FixtureClaudeLauncher(onLaunch: { boundary.revoke() })
        let pool = boundary.claudePool(policy: .configured, launcher: launcher)
        #expect(boundary.activate(vision: true))
        do {
            _ = try await pool.checkout(launch())
            Issue.record("Revoked launch escaped with a process handle")
        } catch { #expect(error is CancellationError) }
        #expect(launcher.launchCount == 1)
        #expect(!launcher.process.isRunning)
        #expect(launcher.process.sentCount == 0)
    }
}

private final class FixtureClaudeLauncher: ClaudeCodeLauncher, @unchecked Sendable {
    private let lock = NSLock()
    private var launches = 0
    private let onLaunch: @Sendable () -> Void
    let process = FixtureClaudeProcess()

    init(onLaunch: @escaping @Sendable () -> Void = {}) { self.onLaunch = onLaunch }
    var launchCount: Int { lock.withLock { launches } }

    func launch(_ launch: ClaudeCodeLaunch) throws -> any ClaudeCodeProcessHandle {
        lock.withLock { launches += 1 }
        onLaunch()
        return process
    }
}

private final class FixtureClaudeProcess: ClaudeCodeProcessHandle, @unchecked Sendable {
    let processIdentifier: Int32 = 947
    private let lock = NSLock()
    private var running = true
    private var sent = 0
    private var failure: GenerationCutOff?
    var outputFailure: GenerationCutOff? { lock.withLock { failure } }
    func markOutputFailure(_ value: GenerationCutOff) { lock.withLock { failure = value } }
    let lines = AsyncStream<String> { continuation in
        continuation.yield("synthetic output")
        continuation.finish()
    }

    var isRunning: Bool { lock.withLock { running } }
    var sentCount: Int { lock.withLock { sent } }

    func send(_ line: String) throws {
        try lock.withLock {
            guard running else { throw LumiereError.invalidInput("Fixture stopped") }
            sent += 1
        }
    }

    func terminate() { lock.withLock { running = false } }
}
