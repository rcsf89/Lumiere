import Foundation
import VersaillesCore
import VersaillesPlatform
import VersaillesProviders
import VersaillesRuntime

/// A one-way lifetime boundary for exactly one coordinator, including its initial build.
/// Old observers/transports can retain this object, but no later coordinator can reopen it.
final class WindowsSessionBoundary: @unchecked Sendable {
    private enum State { case building, active(vision: Bool), revoked }
    private let lock = NSLock()
    private var state: State = .building
    /// Raw handles only (no reference cycle to the boundary-wrapped handle).
    private var claudeProcesses: [ObjectIdentifier: any ClaudeCodeProcessHandle] = [:]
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
        let processes = lock.withLock { () -> [any ClaudeCodeProcessHandle] in
            state = .revoked
            captureGate.invalidate()
            let retired = Array(claudeProcesses.values)
            claudeProcesses.removeAll()
            return retired
        }
        // Request termination, without waiting for the external process to exit.
        // Old handles cannot send again once the boundary is revoked.
        for process in processes { process.terminate() }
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
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try boundary.checkActive()
                    for try await data in base.stream(request) {
                        try boundary.checkActive()
                        continuation.yield(data)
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

/// Claude's auth-status test does not use HTTPTransport. Apply the same
/// lifetime guard to its separate command launch, as well as result delivery.
struct WindowsSettingsCommandRunner: ClaudeCodeCommandRunner {
    let boundary: WindowsSessionBoundary
    let base: any ClaudeCodeCommandRunner

    func run(executable: URL, arguments: [String], environment: [String: String], timeout: Duration) async
        -> (status: Int32, output: Data)? {
        guard boundary.isActive, !Task.isCancelled else { return nil }
        let result = await base.run(executable: executable, arguments: arguments,
                                    environment: environment, timeout: timeout)
        guard boundary.isActive, !Task.isCancelled else { return nil }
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
