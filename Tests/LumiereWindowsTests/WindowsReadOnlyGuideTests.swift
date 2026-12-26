import Foundation
import Dispatch
import Testing
import LumiereCore
@testable import LumiereWindows

@Suite("Windows tree-only guide and bounded reader (synthetic)")
struct WindowsReadOnlyGuideTests {
    private let app = AppRef(bundleID: nil, name: "SyntheticEditor", pid: 7)
    private let scope = WindowCaptureIdentity(pid: 7, token: 22, frame: Rect(x: -320, y: 0, width: 320, height: 240))
    private let mark = Rect(x: -180, y: 40, width: 90, height: 24)

    private func node(_ id: String, _ role: ElementRole, _ name: String, parent: String? = nil) -> ScreenElement {
        ScreenElement(id: ElementID(rawValue: id), role: role, rawRole: "", title: name,
                      frame: mark, parent: parent.map(ElementID.init(rawValue:)), app: app)
    }
    private func tree(_ nodes: [ScreenElement]) -> AccessibilitySnapshot {
        var tree = AccessibilitySnapshot(app: app, windowTitle: nil, elements: nodes, capturedAt: Date())
        tree.windowCaptureIdentity = scope
        return tree
    }

    @Test func explicitGrammarOnly() {
        #expect(WindowsReadOnlyGuide.parse("Mostra-me onde fica: Ficheiro > Guardar") == .target(name: "Guardar", group: "Ficheiro"))
        #expect(WindowsReadOnlyGuide.parse("/guia GUARDAR") == .target(name: "GUARDAR", group: nil))
        #expect(WindowsReadOnlyGuide.parse("clica em Guardar") == nil)
        #expect(WindowsReadOnlyGuide.parse("/guia") == .invalid)
        #expect(WindowsReadOnlyGuide.parse("/guias locais") == nil)
        #expect(WindowsReadOnlyGuide.parse("Mostra-me\u{00a0}onde\nfica: Guardar") == .invalid)
        for marker in ["/guia", "mostra-me onde fica"] {
            for separator in ["\t", "\n", "\u{00a0}", "\u{200b}", ";"] {
                #expect(WindowsReadOnlyGuide.parse(marker + separator + "Guardar") == .invalid)
            }
        }
        #expect(WindowsReadOnlyGuide.parse("/guia Guardar\nAbre a aplicação") == .invalid)
        #expect(WindowsReadOnlyGuide.parse("/guia A > B > C") == .invalid)
    }

    @Test func duplicateLabelNeedsAUniqueNamedAncestor() {
        let nodes = [node("tools", .toolbar, "Edição"), node("file", .group, "Ficheiro"),
                     node("a", .button, "Guardar", parent: "tools"), node("b", .button, "Guardar", parent: "file")]
        #expect(WindowsReadOnlyGuide.resolve(.target(name: "guardar", group: nil), in: tree(nodes), scope: scope) == .ambiguous)
        #expect(WindowsReadOnlyGuide.resolve(.target(name: "guardar", group: "ficheiro"), in: tree(nodes), scope: scope) == .marked(mark))
        #expect(WindowsReadOnlyGuide.resolve(.target(name: "guardar", group: "vista"), in: tree(nodes), scope: scope) == .unavailable)
        var malformed = nodes
        malformed[0].parent = malformed[0].id
        #expect(WindowsReadOnlyGuide.resolve(.target(name: "guardar", group: "ficheiro"), in: tree(malformed), scope: scope) == .unavailable)
    }

    @Test func secretsTruncationStaleScopeAndInvalidGeometryAreNeverMarked() {
        var nodes = [node("b", .button, "Guardar")]
        let request = WindowsReadOnlyGuide.Request.target(name: "Guardar", group: nil)
        var truncated = tree(nodes); truncated.truncated = true
        #expect(WindowsReadOnlyGuide.resolve(request, in: truncated, scope: scope) == .unavailable)
        var stale = tree(nodes); stale.windowCaptureIdentity = nil
        #expect(WindowsReadOnlyGuide.resolve(request, in: stale, scope: scope) == .unavailable)
        nodes[0].frame = Rect(x: -320, y: -2, width: 50, height: 20)
        #expect(WindowsReadOnlyGuide.resolve(request, in: tree(nodes), scope: scope) == .unavailable)
        nodes[0].frame = mark
        nodes.append(node("secret", .textField, "Código"))
        nodes[1].subrole = "AXSecureTextField"
        #expect(WindowsReadOnlyGuide.resolve(request, in: tree(nodes), scope: scope) == .unavailable)
        nodes = [node("x", .button, "Outro")]; nodes[0].value = "Guardar"
        #expect(WindowsReadOnlyGuide.resolve(request, in: tree(nodes), scope: scope) == .unavailable)
        #expect(WindowsReadOnlyGuide.resolve(request, in: tree(nodes + nodes), scope: scope) == .unavailable)
    }

    private final class FakeProvider: @unchecked Sendable {
        private let lock = NSLock()
        private var _calls = 0
        let release = DispatchSemaphore(value: 0)
        var calls: Int { lock.withLock { _calls } }
        func blocked() -> Int {
            lock.withLock { _calls += 1 }
            _ = release.wait(timeout: .now() + .seconds(8))
            return 91  // a late result, not for the cancelled/timed-out caller
        }
        func waitForStart() async throws {
            let end = ContinuousClock.now.advanced(by: .seconds(3))
            while calls == 0, ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(5)) }
            try #require(calls == 1)
        }
    }

    @Test func stopDoesNotWaitForANonCooperativeProviderOrQueueAnotherRead() async throws {
        let lane = WindowsSnapshotReadLane(), provider = FakeProvider()
        defer { provider.release.signal() }
        let pending = Task { try await lane.read(within: .seconds(5)) { provider.blocked() } }
        try await provider.waitForStart()
        pending.cancel()
        await #expect(throws: CancellationError.self) { _ = try await pending.value }
        await #expect(throws: WindowsSnapshotReadLane.Failure.occupied) { _ = try await lane.read { provider.blocked() } }
        #expect(provider.calls == 1)
    }

    @Test func timeoutDoesNotRecycleLaneUntilActualNativeReadReturns() async throws {
        let lane = WindowsSnapshotReadLane(), provider = FakeProvider()
        defer { provider.release.signal() }
        let pending = Task { try await lane.read(within: .milliseconds(600)) { provider.blocked() } }
        try await provider.waitForStart()
        await #expect(throws: WindowsSnapshotReadLane.Failure.deadline) { _ = try await pending.value }
        await #expect(throws: WindowsSnapshotReadLane.Failure.occupied) { _ = try await lane.read { provider.blocked() } }
        #expect(provider.calls == 1)
        provider.release.signal()
        var result: Int?
        let end = ContinuousClock.now.advanced(by: .seconds(3))
        repeat {
            do { result = try await lane.read { 29 } } catch WindowsSnapshotReadLane.Failure.occupied {
                try await Task.sleep(for: .milliseconds(5))
            }
        } while result == nil && ContinuousClock.now < end
        #expect(result == 29)
    }
}
