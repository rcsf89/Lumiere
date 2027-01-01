import Foundation
import LumiereCore
import LumierePlatform
import LumiereProviders
import LumiereRuntime

/// A one-way lifetime boundary for exactly one coordinator, including its initial build.
/// Old observers/transports can retain this object, but no later coordinator can reopen it.
final class WindowsSessionBoundary: @unchecked Sendable {
    private enum State { case building, active(vision: Bool), revoked }
    private let lock = NSLock()
    private var state: State = .building
    /// Raw handles only (no reference cycle to the boundary-wrapped handle).
    private var claudeProcesses: [ObjectIdentifier: any ClaudeCodeProcessHandle] = [:]
    /// Only short commands explicitly admitted to this boundary, never global processes.
    private var settingsCommands: [ObjectIdentifier: SettingsCommandLease] = [:]
    let generation: UInt64
    let captureGate = WindowsCaptureGate()

    init(generation: UInt64) { self.generation = generation }

    func activate(vision: Bool) -> Bool {
        lock.withLock {
            guard case .building = state else { return false }
            state = .active(vision: vision)
            if vision { captureGate.open(generation) }
            return true
        }
    }

    func revoke() {
        let retired = lock.withLock { () -> ([any ClaudeCodeProcessHandle], [SettingsCommandLease]) in
            state = .revoked
            captureGate.invalidate()
            let processes = Array(claudeProcesses.values)
            let commands = Array(settingsCommands.values)
            claudeProcesses.removeAll()
            settingsCommands.removeAll()
            return (processes, commands)
        }
        // Cancel only the leases/processes this exact boundary admitted, without
        // waiting for an external child or taking the boundary lock again.
        for command in retired.1 { command.cancel() }
        for process in retired.0 { process.terminate() }
    }

    /// The launch can race a settings change: never return a handle that
    /// started but could not be registered on the still-active boundary.
    func registerClaudeProcess(_ process: any ClaudeCodeProcessHandle) throws {
        let registered = lock.withLock {
            guard case .active = state else { return false }
            claudeProcesses[ObjectIdentifier(process)] = process
            return true
        }
        guard registered else { throw CancellationError() }
    }

    func forgetClaudeProcess(_ process: any ClaudeCodeProcessHandle) {
        lock.withLock { _ = claudeProcesses.removeValue(forKey: ObjectIdentifier(process)) }
    }

    func registerSettingsCommand(_ lease: SettingsCommandLease) -> Bool {
        lock.withLock {
            guard case .active = state else { return false }
            settingsCommands[ObjectIdentifier(lease)] = lease
            return true
        }
    }

    func forgetSettingsCommand(_ lease: SettingsCommandLease) {
        lock.withLock { _ = settingsCommands.removeValue(forKey: ObjectIdentifier(lease)) }
    }

    func claudePool(policy: SessionProviderPolicy,
                    launcher: any ClaudeCodeLauncher = FoundationClaudeCodeLauncher()) -> ClaudeCodeProcessPool {
        // Windows does not retain a warm remote process or its previous prompt
        // across requests/settings. The shared upstream pool is not used.
        ClaudeCodeProcessPool(launcher: WindowsSessionClaudeLauncher(boundary: self,
            allowed: policy == .configured, base: launcher), keepsWarm: false)
    }

    var isActive: Bool {
        lock.withLock { if case .active = state { return true }; return false }
    }

    var allowsCapture: Bool {
        lock.withLock { if case let .active(vision) = state { return vision }; return false }
    }

    func checkActive() throws {
        try Task.checkCancellation()
        guard isActive else { throw CancellationError() }
    }

    func checkSecretRead() throws {
        try Task.checkCancellation()
        let allowed = lock.withLock { if case .revoked = state { return false }; return true }
        guard allowed else { throw CancellationError() }
    }
}

/// Guard every provider HTTP request, including lazy/retried streams and speech requests.
/// No claim is made that an already delivered request can be recalled.
struct WindowsSessionTransport: HTTPTransport {
    let boundary: WindowsSessionBoundary
    let base: any HTTPTransport

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        try boundary.checkActive()
        let response = try await base.send(request)
        try boundary.checkActive()
        return response
    }

    func stream(_ request: HTTPRequest) -> AsyncThrowingStream<Data, Error> {
        // The unstructured pump does not inherit caller cancellation. Reject
        // an already cancelled/revoked invocation before it can create a task.
        do { try boundary.checkActive() }
        catch { return AsyncThrowingStream { $0.finish(throwing: error) } }
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try boundary.checkActive()
                    for try await data in base.stream(request) {
                        try boundary.checkActive()
                        if case .terminated = continuation.yield(data) { throw CancellationError() }
                    }
                    try boundary.checkActive()
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func warmUp(host: String, port: Int) async {
        guard boundary.isActive, !Task.isCancelled else { return }
        await base.warmUp(host: host, port: port)
    }
}

/// Provider construction may look up a key, but a withdrawn build cannot continue to
/// resolve keys or return a lookup that completed after revocation.
struct WindowsSessionSecrets: SecretStore {
    let boundary: WindowsSessionBoundary
    let store: any SecretStore

    func secret(for ref: SecretRef) async throws -> Secret? {
        try boundary.checkSecretRead()
        let key = try await store.secret(for: ref)
        try boundary.checkSecretRead()
        return key
    }

    func setSecret(_ secret: Secret, for ref: SecretRef) async throws {
        try boundary.checkActive()
        try await store.setSecret(secret, for: ref)
        try boundary.checkActive()
    }

    func removeSecret(for ref: SecretRef) async throws {
        try boundary.checkActive()
        try await store.removeSecret(for: ref)
        try boundary.checkActive()
    }
}

/// State used only under the assembly's session lock. Starting a save is the
/// same synchronous decision that revokes the outstanding connection test.
/// A later credential lookup or report cannot adopt a new test's permission.
struct WindowsSettingsTestState {
    private(set) var isSaving = false
    private var current: WindowsSessionBoundary?

    var hasTest: Bool { current != nil }

    mutating func beginSave() -> Bool {
        guard !isSaving else { return false }
        isSaving = true
        revokeTest()
        return true
    }

    mutating func endSave() { isSaving = false }

    /// Called under the assembly's session lock, which also owns the WTS fence.
    /// A delayed settings callback cannot mint a new boundary after lock/unlock.
    mutating func beginAuthorizedTest(generation: UInt64, available: Bool,
                                      expectedEpoch: UInt64, observedEpoch: UInt64) -> WindowsSessionBoundary? {
        guard available, expectedEpoch == observedEpoch else { return nil }
        return beginTest(generation: generation)
    }

    mutating func beginTest(generation: UInt64) -> WindowsSessionBoundary? {
        guard !isSaving else { return nil }
        revokeTest()
        let boundary = WindowsSessionBoundary(generation: generation)
        guard boundary.activate(vision: false) else { return nil }
        current = boundary
        return boundary
    }

    func accepts(_ boundary: WindowsSessionBoundary) -> Bool {
        !isSaving && current === boundary && boundary.isActive
    }

    mutating func finishTest(_ boundary: WindowsSessionBoundary) {
        boundary.revoke()
        if current === boundary { current = nil }
    }

    mutating func revokeTest() {
        current?.revoke()
        current = nil
    }
}

/// One cancellable short-command task. Attach can race revocation; the
/// cancellation is remembered and delivered once the task has been installed.
final class SettingsCommandLease: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var cancellation: (@Sendable () -> Void)?
    var isCancelled: Bool { lock.withLock { cancelled } }

    func attach(_ action: @escaping @Sendable () -> Void) {
        let runNow = lock.withLock {
            if cancelled { return true }
            cancellation = action
            return false
        }
        if runNow { action() }
    }

    func cancel() {
        let action = lock.withLock {
            cancelled = true
            let action = cancellation
            cancellation = nil
            return action
        }
        action?()
    }

    func disarm() { lock.withLock { cancellation = nil } }
}

/// Claude's auth-status test does not use HTTPTransport. A short command is
/// attached only to the same one-way settings-test boundary, before launch.
struct WindowsSettingsCommandRunner: ClaudeCodeCommandRunner {
    let boundary: WindowsSessionBoundary
    let base: any ClaudeCodeCommandRunner

    func run(executable: URL, arguments: [String], environment: [String: String], timeout: Duration) async
        -> (status: Int32, output: Data)? {
        let lease = SettingsCommandLease()
        guard !Task.isCancelled, boundary.registerSettingsCommand(lease) else { return nil }
        defer {
            lease.disarm()
            boundary.forgetSettingsCommand(lease)
        }
        // Arm this particular Task only after its cancellation action is
        // installed. A lock/save between registration and arming has already
        // revoked the lease; no new authority is sampled after an await.
        let launch = AsyncStream<Void>.makeStream()
        let task = Task { [boundary, base] () -> (status: Int32, output: Data)? in
            for await _ in launch.stream { break }
            guard !Task.isCancelled, !lease.isCancelled, boundary.isActive else { return nil }
            return await base.run(executable: executable, arguments: arguments,
                                  environment: environment, timeout: timeout)
        }
        lease.attach { task.cancel() }
        let result = await withTaskCancellationHandler {
            guard !Task.isCancelled, !lease.isCancelled else { lease.cancel(); launch.continuation.finish(); return nil as (status: Int32, output: Data)? }
            launch.continuation.yield(())
            launch.continuation.finish()
            return await task.value
        } onCancel: { lease.cancel() }
        guard boundary.isActive, !Task.isCancelled, !lease.isCancelled else { return nil }
        return result
    }
}

/// Claude Code is not an HTTP provider. Bound its separate process launch
/// and pipe writes to the same one-way Windows session lifetime.
struct WindowsSessionClaudeLauncher: ClaudeCodeLauncher {
    let boundary: WindowsSessionBoundary
    let allowed: Bool
    let base: any ClaudeCodeLauncher

    func launch(_ launch: ClaudeCodeLaunch) throws -> any ClaudeCodeProcessHandle {
        guard allowed else { throw CancellationError() }
        try boundary.checkActive()
        let raw = try base.launch(launch)
        do {
            try boundary.registerClaudeProcess(raw)
            try boundary.checkActive()
            return WindowsSessionClaudeHandle(boundary: boundary, base: raw)
        } catch {
            raw.terminate()
            boundary.forgetClaudeProcess(raw)
            throw error
        }
    }
}

final class WindowsSessionClaudeHandle: ClaudeCodeProcessHandle, Sendable {
    private let boundary: WindowsSessionBoundary
    private let base: any ClaudeCodeProcessHandle

    init(boundary: WindowsSessionBoundary, base: any ClaudeCodeProcessHandle) {
        self.boundary = boundary
        self.base = base
    }

    var processIdentifier: Int32 { base.processIdentifier }
    var isRunning: Bool { boundary.isActive && base.isRunning }
    // The boundary wrapper must not turn a typed pipe overflow into silent EOF.
    var outputFailure: GenerationCutOff? { base.outputFailure }

    var lines: AsyncStream<String> {
        AsyncStream { continuation in
            let task = Task { [boundary, base] in
                guard boundary.isActive, !Task.isCancelled else { continuation.finish(); return }
                for await line in base.lines {
                    guard boundary.isActive, !Task.isCancelled else { break }
                    continuation.yield(line)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func send(_ line: String) throws {
        try boundary.checkActive()
        try base.send(line)
        try boundary.checkActive()
    }

    func terminate() {
        base.terminate()
        boundary.forgetClaudeProcess(base)
    }

    deinit { terminate() }
}
