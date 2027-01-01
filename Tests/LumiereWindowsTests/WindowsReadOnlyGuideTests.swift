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

    @Test func everyTypedAliasUsesTheSameExactLocalGrammar() {
        let cases = [
            ("/GUIA", "Ficheiro", "Guardar"), ("/guide", "File", "Save"), ("/GUÍA", "Archivo", "Guardar"),
            ("/REPÉRER", "Fichier", "Enregistrer"), ("/ZEIGEN", "Datei", "Speichern"),
            ("/ガイド", "ファイル", "保存"), ("/定位", "文件", "保存")
        ]
        for (marker, group, name) in cases {
            for spelling in [marker, marker.decomposedStringWithCanonicalMapping] {
                #expect(WindowsReadOnlyGuide.parse(spelling + ": " + group + " > " + name) == .target(name: name, group: group))
                #expect(WindowsReadOnlyGuide.parse(spelling + " " + name) == .target(name: name, group: nil))
                for bad in ["", ":", "::" + name, "；" + name, "\t" + name, "\u{00a0}" + name,
                            " " + group + ">" + name, " " + group + " ＞ " + name, " " + group + " > "] {
                    #expect(WindowsReadOnlyGuide.parse(spelling + bad) == .invalid)
                }
            }
        }
        for malformed in ["／guide Save", "/ guide Save", "/gu\u{200b}ide Save", "/ガイド保存", "/定位保存"] {
            #expect(WindowsReadOnlyGuide.parse(malformed) == .invalid)
        }
        for ordinary in ["/guias locais", "/guidelines", "/zeigenlassen", "guide me", "指向 保存"] {
            #expect(WindowsReadOnlyGuide.parse(ordinary) == nil)
        }
    }

    @Test func translatedAliasesStillRequireOneNonSensitiveTargetAndWholeScope() throws {
        let name = "Éditer", group = "Édition"
        let one = node("a", .button, name, parent: "t")
        let nodes = [node("t", .toolbar, group), one]
        let request = try #require(WindowsReadOnlyGuide.parse("/repérer: " + group.decomposedStringWithCanonicalMapping + " > ÉDITER"))
        #expect(WindowsReadOnlyGuide.resolve(request, in: tree(nodes), scope: scope) == .marked(mark))
        #expect(WindowsReadOnlyGuide.resolve(request, in: tree(nodes + [node("b", .button, name, parent: "t")]), scope: scope) == .ambiguous)
        var secret = node("s", .textField, "Secret", parent: "t")
        secret.subrole = "AXSecureTextField"
        #expect(WindowsReadOnlyGuide.resolve(request, in: tree(nodes + [secret]), scope: scope) == .unavailable)
        var stale = tree(nodes); stale.windowCaptureIdentity = nil
        #expect(WindowsReadOnlyGuide.resolve(request, in: stale, scope: scope) == .unavailable)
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

    // Virtual monotonic time controls the deadline, not the host scheduler.
    // The test waits asynchronously for explicit worker events. Only the fake
    // native provider blocks, on a dedicated test thread, as a COM call might.
    private final class Fixture: @unchecked Sendable {
        typealias Job = WindowsSnapshotReadLane.Job
        private let lock = NSLock()
        private var calls = 0
        private var time = DispatchTime(uptimeNanoseconds: 1_000)
        private var alarm: (DispatchTime, Job)?
        private let gate = DispatchSemaphore(value: 0)
        let started = AsyncStream<Void>.makeStream()
        let returned = AsyncStream<Void>.makeStream()
        var count: Int { lock.withLock { calls } }

        func lane(beforeWorker: @escaping Job = {}) -> WindowsSnapshotReadLane {
            WindowsSnapshotReadLane(runtime: .init(now: { [self] in lock.withLock { time } },
                arm: { [self] target, fire in lock.withLock { alarm = (target, fire) } },
                enqueue: { [self] job in
                    Thread.detachNewThread { [self] in beforeWorker(); job(); returned.continuation.yield(()) }
                }))
        }
        func blocked() -> Int {
            lock.withLock { calls += 1 }
            started.continuation.yield(())
            gate.wait()
            return 91 // must never reach the caller after Stop or deadline
        }
        func unexpectedRead() -> Int { lock.withLock { calls += 1 }; return 0 }
        func release() { gate.signal() }
        func reachDeadline(deliverAlarm: Bool) throws {
            let fire: Job? = lock.withLock {
                guard let (deadline, action) = alarm else { return nil }
                time = deadline
                alarm = nil
                return action
            }
            let action = try #require(fire)
            if deliverAlarm { action() }
        }
        func wait(_ stream: AsyncStream<Void>) async throws {
            var iterator = stream.makeAsyncIterator()
            let event: Void? = await iterator.next()
            try #require(event != nil)
        }
    }

    @Test(.timeLimit(.minutes(1))) func stopDoesNotWaitForANonCooperativeProviderOrQueueAnotherRead() async throws {
        let fixture = Fixture(), lane = fixture.lane()
        defer { fixture.release() }
        let pending = Task { try await lane.read { fixture.blocked() } }
        defer { pending.cancel() }
        try await fixture.wait(fixture.started.stream)
        pending.cancel()
        await #expect(throws: CancellationError.self) { _ = try await pending.value }
        await #expect(throws: WindowsSnapshotReadLane.Failure.occupied) { _ = try await lane.read { fixture.unexpectedRead() } }
        #expect(fixture.count == 1)
    }

    @Test(.timeLimit(.minutes(1))) func timeoutDoesNotRecycleLaneUntilActualNativeReadReturns() async throws {
        let fixture = Fixture(), lane = fixture.lane()
        defer { fixture.release() }
        let pending = Task { try await lane.read { fixture.blocked() } }
        defer { pending.cancel() }
        try await fixture.wait(fixture.started.stream)
        try fixture.reachDeadline(deliverAlarm: true)
        await #expect(throws: WindowsSnapshotReadLane.Failure.deadline) { _ = try await pending.value }
        await #expect(throws: WindowsSnapshotReadLane.Failure.occupied) { _ = try await lane.read { fixture.unexpectedRead() } }
        #expect(fixture.count == 1)
        fixture.release()
        try await fixture.wait(fixture.returned.stream)
        let next = try await lane.read { 29 }
        #expect(next == 29)
    }

    @Test(.timeLimit(.minutes(1))) func expiryBeforeWorkerAdmissionSkipsNativeRead() async throws {
        let fixture = Fixture(), canProceed = DispatchSemaphore(value: 0)
        let scheduled = AsyncStream<Void>.makeStream()
        let lane = fixture.lane(beforeWorker: {
            scheduled.continuation.yield(())
            canProceed.wait()
        })
        defer { canProceed.signal() }
        let pending = Task { try await lane.read { fixture.unexpectedRead() } }
        defer { pending.cancel() }
        try await fixture.wait(scheduled.stream)
        try fixture.reachDeadline(deliverAlarm: true)
        await #expect(throws: WindowsSnapshotReadLane.Failure.deadline) { _ = try await pending.value }
        canProceed.signal()
        try await fixture.wait(fixture.returned.stream)
        #expect(fixture.count == 0)
    }

    @Test(.timeLimit(.minutes(1))) func staleNativeResultIsRejectedEvenWhenTimerDeliveryIsLate() async throws {
        let fixture = Fixture(), lane = fixture.lane()
        defer { fixture.release() }
        let pending = Task { try await lane.read { fixture.blocked() } }
        defer { pending.cancel() }
        try await fixture.wait(fixture.started.stream)
        try fixture.reachDeadline(deliverAlarm: false)
        fixture.release()
        await #expect(throws: WindowsSnapshotReadLane.Failure.deadline) { _ = try await pending.value }
        #expect(fixture.count == 1)
    }
}
