import Foundation
import Testing
@testable import LumiereProviders

@Suite("Bounded short Claude metadata commands", .timeLimit(.minutes(1)))
struct ClaudeShortCommandSafetyTests {
    @Test func collectorOnlyPublishesCompleteWithinLimitOutput() {
        let collector = ShortCommandOutputCollector(limit: 4)
        #expect(collector.append(Data([1, 2])) == .admitted)
        #expect(collector.completedData == nil)
        #expect(collector.append(Data([3, 4])) == .admitted)
        #expect(collector.finish())
        #expect(collector.completedData == Data([1, 2, 3, 4]))
        #expect(collector.append(Data([5])) == .ignored)

        let failed = ShortCommandOutputCollector(limit: 4)
        #expect(failed.append(Data([1, 2])) == .admitted)
        #expect(failed.append(Data([3, 4, 5])) == .overflow)
        #expect(failed.append(Data([1])) == .ignored)
        #expect(!failed.finish())
        #expect(failed.completedData == nil)
        #expect(!failed.isOpen)
    }

    private static let executable: String = {
        #if os(Windows)
        return #"C:\Users\fixture\.local\bin\claude.exe"#
        #else
        return "/fixture/.local/bin/claude"
        #endif
    }()

    private static var discoveryEnvironment: [String: String] {
        #if os(Windows)
        ["USERPROFILE": #"C:\Users\fixture"#]
        #else
        ["HOME": "/fixture"]
        #endif
    }

    private func discovery(status: Int32, body: Data) -> ClaudeCodeDiscovery {
        ClaudeCodeDiscovery(environment: Self.discoveryEnvironment,
            runner: ShortCommandFixtureResult(status: status, output: body),
            isExecutable: { $0 == Self.executable })
    }

    @Test(arguments: [
        #"{"loggedIn":1}"#, #"{"loggedIn":0}"#, #"{"loggedIn":"true"}"#,
        #"{"loggedIn":null}"#, #"{}"#, #"[]"#, "Logged in"
    ])
    func malformedLoginReceiptCannotReportReady(_ body: String) async {
        let data = Data(body.utf8)
        let discovery = discovery(status: 0, body: data)
        #expect(ClaudeCodeDiscovery.parseLoggedIn(data) == nil)
        #expect(await discovery.state() == .unconfirmed(executable: URL(fileURLWithPath: Self.executable)))
    }

    @Test func nonzeroExitCannotClaimSignedInAndExplicitSignedOutIsStillRecognised() async {
        let valid = Data(#"{"loggedIn":true}"#.utf8)
        #expect(await discovery(status: 0, body: valid).state() == .ready(executable: URL(fileURLWithPath: Self.executable)))
        for status: Int32 in [1, 7, -1] {
            #expect(await discovery(status: status, body: valid).state() == .unconfirmed(executable: URL(fileURLWithPath: Self.executable)))
        }
        let no = Data(#"{"loggedIn":false}"#.utf8)
        #expect(await discovery(status: 1, body: no).state() == .notSignedIn(executable: URL(fileURLWithPath: Self.executable)))
    }

    @Test func oversizedInjectedStatusIsRejectedBeforeDecodingEvenWithValidJSONPrefix() async {
        var data = Data(#"{"loggedIn":true}"#.utf8)
        data.append(Data(repeating: 0x20, count: ShortCommandOutputCollector.maximumResponseBytes - data.count))
        #expect(ClaudeCodeDiscovery.parseLoggedIn(data) == true)
        data.append(0x20)
        #expect(ClaudeCodeDiscovery.parseLoggedIn(data) == nil)
        #expect(await discovery(status: 0, body: data).state() == .unconfirmed(executable: URL(fileURLWithPath: Self.executable)))
    }

    #if !os(Windows)
    private let shell = URL(fileURLWithPath: "/bin/sh")
    private let environment = ["PATH": "/usr/bin:/bin"]

    @Test func realSyntheticPipeRejectsOverflowWithoutReturningAnyPartialJSON() async throws {
        // Only a shell fixture: valid JSON prefix and enough inert whitespace
        // to exceed the cap, with no external service or file input.
        let script = #"printf '{"loggedIn":true}'; head -c 1048576 /dev/zero | tr '\000' ' '"#
        let output = await FoundationClaudeCodeLauncher().run(executable: shell,
            arguments: ["-c", script], environment: environment, timeout: .seconds(10))
        #expect(output == nil)
    }

    @Test func completeSyntheticCommandReturnsExactBytesAndPreservesExitStatus() async throws {
        let result = await FoundationClaudeCodeLauncher().run(executable: shell,
            arguments: ["-c", #"printf '{"loggedIn":true}'; exit 7"#], environment: environment, timeout: .seconds(10))
        #expect(result?.status == 7)
        #expect(result?.output == Data(#"{"loggedIn":true}"#.utf8))
    }

    @Test func inheritedStdoutNeverCountsAsCompleteAndDoesNotHoldCommandPastDeadline() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lumiere-auth-eof-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let release = folder.appendingPathComponent("release")
        let marker = folder.appendingPathComponent("started")
        // The parent exits, but a bounded synthetic descendant retains stdout.
        // We release the descendant with our fixture file after the call returns;
        // the guard loop ensures it also exits on a broken implementation.
        let script = #"""
        (
          n=0
          while [ ! -f "$1/release" ] && [ -d "$1" ] && [ $n -lt 200 ]; do
            n=$((n + 1)); sleep 0.05
          done
        ) &
        printf '{"loggedIn":true}'
        : > "$1/started"
        exit 0
        """#
        let result = await FoundationClaudeCodeLauncher().run(executable: shell,
            arguments: ["-c", script, "fixture", folder.path], environment: environment, timeout: .seconds(2))
        try Data().write(to: release)
        #expect(FileManager.default.fileExists(atPath: marker.path))
        #expect(result == nil)
    }

    @Test func cancellingAnAdmittedShortCommandCannotReturnLateSuccess() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lumiere-auth-inflight-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let marker = folder.appendingPathComponent("launched")
        let task = Task {
            await FoundationClaudeCodeLauncher().run(executable: shell,
                arguments: ["-c", #"printf '{"loggedIn":true}'; : > "$1"; exec sleep 10"#, "fixture", marker.path],
                environment: environment, timeout: .seconds(30))
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !FileManager.default.fileExists(atPath: marker.path), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        let started = FileManager.default.fileExists(atPath: marker.path)
        task.cancel()
        let result = await task.value
        #expect(started)
        // Without cancellation the synthetic child exits with valid JSON, so
        // merely waiting for natural EOF would return a false success here.
        #expect(result == nil)
    }

    @Test func preCancelledShortCommandDoesNotLaunchEvenASyntheticChild() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lumiere-auth-cancel-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let marker = folder.appendingPathComponent("launched")
        let result = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await FoundationClaudeCodeLauncher().run(executable: shell,
                arguments: ["-c", #": > "$1""#, "fixture", marker.path], environment: environment, timeout: .seconds(3))
        }.value
        #expect(result == nil)
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }
    #endif
}

private struct ShortCommandFixtureResult: ClaudeCodeCommandRunner {
    let status: Int32
    let output: Data
    func run(executable: URL, arguments: [String], environment: [String: String], timeout: Duration) async -> (status: Int32, output: Data)? {
        (status, output)
    }
}
