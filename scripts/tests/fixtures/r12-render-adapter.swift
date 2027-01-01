// Actual gate + actual synchronous source on a fake WinSDK worker. No live
// desktop, input, image source, model, or Windows SDK is part of this harness.
import Foundation
import Dispatch
import LumiereCore
import LumierePlatform
import WinSDK

private func wait(_ semaphore: DispatchSemaphore, _ why: String) async {
    let result = await Task.detached { semaphore.wait(timeout: .now()+3) == .success }.value
    precondition(result, "fixture did not reach \(why)")
}

private final class ClockRig: @unchecked Sendable {
    let os: FixtureOS
    let entry = DispatchSemaphore(value: 0)
    let releaseEntry = DispatchSemaphore(value: 0)
    let done = DispatchSemaphore(value: 0)
    private let queue = DispatchQueue(label: "fixture.scoped-render")
    private let lock = NSLock()
    private let dpi: Int
    private let holdEntry: Bool
    private var ticks: UInt64 = 10_000_000_000
    private var deadline: UInt64 = 0
    private var timer: WindowsSnapshotReadLane.Job?
    private var active = 0, queued = 0, peak = 0
    init(os: FixtureOS, dpi: Int = 3, holdEntry: Bool = false) { self.os = os; self.dpi = dpi; self.holdEntry = holdEntry }
    func lane() -> WindowsSnapshotReadLane {
        WindowsSnapshotReadLane(runtime: .init(now: { [self] in lock.withLock { DispatchTime(uptimeNanoseconds: ticks) } },
            arm: { [self] stop, callback in lock.withLock { deadline = stop.uptimeNanoseconds; timer = callback } },
            enqueue: { [self] job in
                let ordinal = lock.withLock { queued += 1; return queued }
                queue.async { [self] in
                    lock.withLock { active += 1; peak = max(peak, active) }
                    fixtureEnterWorker(dpi: dpi)
                    defer {
                        fixtureLeaveWorker(); lock.withLock { active -= 1 }; done.signal()
                    }
                    if ordinal == 1 {
                        entry.signal()
                        if holdEntry {
                            precondition(releaseEntry.wait(timeout: .now()+10) == .success, "held worker entry watchdog")
                        }
                    }
                    os.noteWorkerTaskLocal(WindowsLiveVisionPass.current != nil)
                    job()
                }
            }))
    }
    func expire(fireTimer: Bool) {
        let callback = lock.withLock { () -> WindowsSnapshotReadLane.Job? in
            precondition(deadline > ticks && timer != nil)
            ticks = deadline
            return timer
        }
        if fireTimer { callback?() }
    }
    var counters: (Int, Int, Int) { lock.withLock { (queued, active, peak) } }
}

private struct Fixture: Sendable {
    let os: FixtureOS
    let rig: ClockRig
    let lane: WindowsSnapshotReadLane
    let gate: WindowsCaptureGate
    let reader: WindowsAccessibilityReader
    let configuration: CaptureConfiguration
    init(block: FixtureBlock = .none, evidence: WindowsAccessibilityReader.Evidence = .matching,
         workerDpi: Int = 3, holdEntry: Bool = false, window: FixtureWindow = FixtureWindow(),
         ambiguous: Bool = false, desktop: Bool = true, display: UInt32 = 5,
         codecFailure: Bool = false, printFails: Bool = false, failRestore: Bool = false, open: Bool = true,
         maxDimension: Int = 64) {
        os = FixtureOS(block: block, codecFailure: codecFailure, printFails: printFails, failRestore: failRestore)
        os.setWindow(window); os.setDesktop(desktop); if ambiguous { os.setAmbiguousWindow() }
        FixtureOS.world.use(os)
        rig = ClockRig(os: os, dpi: workerDpi, holdEntry: holdEntry)
        lane = rig.lane()
        gate = WindowsCaptureGate()
        if open { gate.open(9) }
        reader = WindowsAccessibilityReader(evidence: evidence, window: window)
        configuration = CaptureConfiguration(display: DisplayID(rawValue: display), maxDimension: maxDimension,
            format: .jpeg(quality: 0.55), idleFPS: 1, activeFPS: 2, changeThreshold: 0, excludeOwnWindows: true, showsCursor: false)
    }
    func capture(reader other: WindowsAccessibilityReader? = nil) async throws -> ScreenFrame {
        try await gate.capture(configuration, reader: other ?? reader, renderLane: lane)
    }
    func begin() -> Task<ScreenFrame, Error> { Task { try await capture() } }
    func assertReleased(singleWorker: Bool = true) {
        precondition(os.resourcesAreReleased)
        precondition(!os.events.contains("forbidden-bitblt") && !os.events.contains("watchdog"))
        if singleWorker { precondition(os.threads.count <= 1, "GDI/codec resource used another worker thread") }
        precondition(rig.counters.1 == 0 && rig.counters.2 <= 1)
    }
    func assertNoPixelsAfterPrint() {
        let native = os.events.filter { $0 != "metadata" }
        precondition(native == ["getDC","createDC","createBitmap","select","print-enter","print-return",
                                "restore","deleteDC","deleteBitmap","releaseDC"], "retired render sequence: \(native)")
        precondition(os.allocations == 0 && os.encoderInput.isEmpty && reader.masksRead == 1)
        assertReleased()
    }
    func assertOccupied() async {
        let another = WindowsAccessibilityReader()
        let result = await Result { try await capture(reader: another) }
        precondition(failure(result) == .occupied, "a blocked render admitted a second worker")
        let successor = WindowsCaptureGate();successor.open(77)
        let otherGate = await Result { try await successor.capture(configuration, reader: WindowsAccessibilityReader(), renderLane: lane) }
        precondition(failure(otherGate) == .occupied, "a later gate tried to bypass the process-wide native slot")
        precondition(rig.counters.0 == 1 && rig.counters.1 == 1 && rig.counters.2 == 1)
    }
}

// Async Result initializer only in this test driver.
private extension Result where Failure == Error {
    init(_ body: () async throws -> Success) async { do { self = .success(try await body()) } catch { self = .failure(error) } }
}
private enum Kind: Equatable { case value, cancelled, deadline, occupied, scope, other }
private func failure<T>(_ result: Result<T, Error>) -> Kind {
    switch result {
    case .success: return .value
    case .failure(let error):
        if error is CancellationError { return .cancelled }
        if let lane = error as? WindowsSnapshotReadLane.Failure { return lane == .deadline ? .deadline : .occupied }
        if error is LumiereError { return .scope }
        return .other
    }
}

private func expectedPixels(scaled: Bool = false) -> [UInt8] {
    var data: [UInt8] = []
    let rows = scaled ? [0,2,4] : Array(0..<6)
    let columns = scaled ? [0,2,4,6] : Array(0..<8)
    for y in rows { for x in columns {
        if (2...3).contains(x) && (2...3).contains(y) { data += [0x18,0x18,0x1C,0xff] }
        else { data += [UInt8(x+23*y+7), UInt8(2*x+5*y+11), UInt8(x*7+y*3+50), 0xff] }
    }}
    return data
}

private func normal(codecFails: Bool, watch: Bool, scaled: Bool = false) async throws {
    let f = Fixture(codecFailure: codecFails, maxDimension: scaled ? 4 : 64)
    let proof = VerifiedWindowCapture(window: f.reader.admitted, generation: 9)
    let pass = WindowsLiveVisionPass(proof: proof, authorized: { true }, interested: { false }, changed: { _ in })
    let frame: ScreenFrame
    if watch {
        frame = try await WindowsLiveVisionPass.$current.withValue(pass) { try await f.capture() }
        precondition(frame.verifiedWindowCapture == pass.proof)
        precondition(!WindowsLiveVisionPass.permits(pass.proof, in: nil) && WindowsLiveVisionPass.permits(pass.proof, in: pass))
    } else {
        frame = try await f.capture()
        precondition(frame.verifiedWindowCapture == proof)
    }
    await wait(f.rig.done, "normal worker exit")
    precondition(!f.os.workerInheritedTaskLocal, "native worker inherited caller TaskLocal")
    precondition(f.reader.masksRead == 2 && f.gate.maySend(frame.verifiedWindowCapture!, reader: f.reader))
    precondition(f.os.encoderInput == expectedPixels(scaled: scaled))
    if codecFails {
        precondition(frame.image.mimeType == "image/png" && Array(frame.image.data.prefix(8)) == [137,80,78,71,13,10,26,10])
        precondition(f.os.events.filter { $0 == "png-fallback" }.count == 1)
    } else {
        precondition(frame.image.mimeType == "image/jpeg" && Array(frame.image.data) == expectedPixels(scaled: scaled), "fake C payload ownership/bytes changed")
        precondition(!f.os.events.contains("png-fallback"))
    }
    precondition(frame.frameInPoints == f.reader.admitted.frame && frame.image.pixelWidth == (scaled ? 4 : 8) && frame.image.pixelHeight == (scaled ? 3 : 6))
    precondition(frame.scale == (scaled ? 0.5 : 1))
    precondition(f.os.allocations == 1)
    f.assertReleased()
    f.gate.invalidate()
    precondition(!f.gate.maySend(frame.verifiedWindowCapture!, reader: f.reader))
    pass.stop()
}

private enum Retreat: String, CaseIterable { case cancel, deadline, clockOnly, reopen, suspend, otherWindow, geometry, lockedDesktop, watchRetired }
private func blockedRender(_ cause: Retreat) async throws {
    let f = Fixture(block: .printWindow)
    let pass = WindowsLiveVisionPass(proof: .init(window: f.reader.admitted, generation: 9),
        authorized: { true }, interested: { false }, changed: { _ in })
    let pending = Task { () throws -> ScreenFrame in
        if cause == .watchRetired { return try await WindowsLiveVisionPass.$current.withValue(pass) { try await f.capture() } }
        return try await f.capture()
    }
    defer { pending.cancel(); pass.stop(); f.os.unblock.signal() }
    await wait(f.os.entered, "blocked PrintWindow")
    precondition(f.os.events.contains("print-enter") && !f.os.events.contains("print-return"))
    var completedWhileHeld = false
    switch cause {
    case .cancel: pending.cancel(); completedWhileHeld = true
    case .deadline: f.rig.expire(fireTimer: true); completedWhileHeld = true
    case .clockOnly: f.rig.expire(fireTimer: false)
    case .reopen:
        f.gate.invalidate(); f.gate.open(9)
        let reused = try f.gate.ticket()
        precondition(reused == 9) // even reuse of public number cannot revive render
    case .suspend: f.gate.suspend(); f.gate.resume()
    case .otherWindow:
        var next = f.os.window; next.token += 1; f.os.setWindow(next)
    case .geometry:
        var next = f.os.window; next.x += 1; f.os.setWindow(next)
    case .lockedDesktop: f.os.setDesktop(false)
    case .watchRetired: pass.stop()
    }
    if completedWhileHeld {
        let outcome = await pending.result
        precondition(failure(outcome) == (cause == .cancel ? .cancelled : .deadline))
        precondition(!f.os.events.contains("print-return") && !f.os.resourcesAreReleased)
        await f.assertOccupied()
    }
    f.os.unblock.signal()
    let result = await pending.result
    await wait(f.rig.done, "late native resource cleanup")
    switch cause {
    case .cancel: precondition(failure(result) == .cancelled)
    case .deadline, .clockOnly: precondition(failure(result) == .deadline)
    default: precondition(failure(result) == .scope)
    }
    f.assertNoPixelsAfterPrint()
    if cause == .cancel || cause == .deadline {
        // The old slot is returned only after actual same-thread cleanup.
        f.gate.invalidate(); f.gate.open(10)
        let newReader = WindowsAccessibilityReader()
        let second = try await f.capture(reader: newReader)
        await wait(f.rig.done, "fresh capture exit")
        precondition(second.verifiedWindowCapture?.generation == 10 && newReader.masksRead == 2)
        precondition(Array(second.image.data) == expectedPixels() && f.rig.counters.0 == 2 && f.rig.counters.2 == 1)
        f.assertReleased(singleWorker: false) // serial queue may choose a new thread for a new job
    }
    print("actual adapter: blocked render / \(cause.rawValue) — no late GetDIBits, encode or publication")
}

private func cancelledAtBoundary(_ phase: FixtureBlock, deadline: Bool, codecFailure: Bool = false) async throws {
    let f = Fixture(block: phase, codecFailure: codecFailure)
    let pending = f.begin()
    defer { pending.cancel(); f.os.unblock.signal() }
    await wait(f.os.entered, "blocked \(phase)")
    if deadline { f.rig.expire(fireTimer: true) } else { pending.cancel() }
    let retired = await pending.result
    precondition(failure(retired) == (deadline ? .deadline : .cancelled))
    await f.assertOccupied()
    f.os.unblock.signal()
    await wait(f.rig.done, "retired \(phase) cleanup")
    f.assertReleased()
    switch phase {
    case .metadata:
        precondition(f.os.events.allSatisfy { $0 == "metadata" } && f.os.allocations == 0)
    case .bits:
        // Already-entered native read is not interruptible. It can finish
        // inside its old private worker, but no encoding or publication starts.
        precondition(f.os.events.contains("bits-return") && !f.os.events.contains("encode-enter"))
    case .encode:
        precondition(f.os.events.contains("encode-return") && f.os.allocations == 1 && f.os.releases == 1)
        precondition(!f.os.events.contains("png-fallback"), "late codec rejection began a PNG fallback")
    default: preconditionFailure("bad fixture phase")
    }
    precondition(f.reader.masksRead == 1) // no final mask read for abandoned image
    print("actual adapter: retired during \(phase), timer=\(deadline), codecFailure=\(codecFailure) — cleaned without late publication")
}

private func preEntry(cancel: Bool) async throws {
    let f = Fixture(holdEntry: true)
    let pending = f.begin()
    defer { pending.cancel(); f.rig.releaseEntry.signal() }
    await wait(f.rig.entry, "queued but unentered worker")
    if cancel { pending.cancel() } else { f.rig.expire(fireTimer: true) }
    let retired = await pending.result
    precondition(failure(retired) == (cancel ? .cancelled : .deadline))
    await f.assertOccupied()
    f.rig.releaseEntry.signal()
    await wait(f.rig.done, "unentered job cleanup")
    precondition(f.os.events.isEmpty && f.os.allocations == 0 && f.reader.masksRead == 1)
    f.assertReleased()
}

private final class WeakPassBox: @unchecked Sendable {
    private let lock = NSLock()
    private weak var value: WindowsLiveVisionPass?
    func save(_ pass: WindowsLiveVisionPass) { lock.withLock { value = pass } }
    var vanished: Bool { lock.withLock { value == nil } }
}
private func noRetainedWatchGraph() async {
    let f = Fixture(block: .printWindow), witness = WeakPassBox()
    var pending: Task<ScreenFrame, Error>? = Task { () throws -> ScreenFrame in
        let pass = WindowsLiveVisionPass(proof: .init(window: f.reader.admitted, generation: 9),
            authorized: { true }, interested: { false }, changed: { _ in })
        witness.save(pass)
        return try await WindowsLiveVisionPass.$current.withValue(pass) { try await f.capture() }
    }
    defer { pending?.cancel(); f.os.unblock.signal() }
    await wait(f.os.entered, "watch worker blocked")
    pending?.cancel()
    let retired = await pending!.result
    pending = nil // discard the completed caller handle before checking weak ownership
    precondition(failure(retired) == .cancelled && witness.vanished,
        "abandoned native worker retained the original visual-pass object")
    f.os.unblock.signal()
    await wait(f.rig.done, "abandoned watch worker cleanup")
    f.assertNoPixelsAfterPrint()
}
private func wrongWatchTarget() async {
    let f = Fixture()
    let mismatched = WindowCaptureIdentity(pid: f.reader.admitted.pid, token: f.reader.admitted.token + 1, frame: f.reader.admitted.frame)
    let pass = WindowsLiveVisionPass(proof: .init(window: mismatched, generation: 9),
        authorized: { true }, interested: { false }, changed: { _ in })
    let outcome = await Result { try await WindowsLiveVisionPass.$current.withValue(pass) { try await f.capture() } }
    precondition(failure(outcome) == .scope && f.rig.counters.0 == 0 && f.reader.masksRead == 0 && f.os.events.isEmpty)
    pass.stop()
}

private enum Refusal: String, CaseIterable { case noTicket, locked, foreignOwn, password, wrongDisplay, ambiguous, missing, wrongWindow, truncated, secureWithoutMask, changedAfter, dpiV1, unaware, printFailure, restoreFailure }
private func refuses(_ kind: Refusal) async {
    let f: Fixture
    switch kind {
    case .noTicket: f = Fixture(open: false)
    case .locked: f = Fixture(desktop: false)
    case .foreignOwn:
        var window = FixtureWindow(); window.pid = 999; f = Fixture(window: window)
    case .password:
        var window = FixtureWindow(); window.passwordManager = true; f = Fixture(window: window)
    case .wrongDisplay: f = Fixture(display: 99)
    case .ambiguous: f = Fixture(ambiguous: true)
    case .missing: f = Fixture(evidence: .missingBefore)
    case .wrongWindow: f = Fixture(evidence: .wrongWindow)
    case .truncated: f = Fixture(evidence: .truncated)
    case .secureWithoutMask: f = Fixture(evidence: .secureWithoutIndependentRect)
    case .changedAfter: f = Fixture(evidence: .changedAfter)
    case .dpiV1: f = Fixture(workerDpi: 2)
    case .unaware: f = Fixture(workerDpi: 1)
    case .printFailure: f = Fixture(printFails: true)
    case .restoreFailure: f = Fixture(failRestore: true)
    }
    let result = await Result { try await f.capture() }
    precondition(failure(result) == .scope, "wrong refusal for \(kind): \(failure(result))")
    if f.rig.counters.0 > 0 { await wait(f.rig.done, "refusal cleanup") }
    f.assertReleased()
    switch kind {
    case .changedAfter:
        precondition(f.reader.masksRead == 2 && f.os.allocations == 1 && f.os.releases == 1)
    case .printFailure, .restoreFailure:
        precondition(f.os.events.contains("print-enter") && !f.os.events.contains("bits-enter") && !f.os.events.contains("encode-enter"))
        precondition(f.os.events.firstIndex(of:"deleteDC")! < f.os.events.firstIndex(of:"deleteBitmap")!)
        if kind == .restoreFailure { precondition(f.os.events.filter { $0 == "restore" }.count == 2) }
    default:
        precondition(!f.os.events.contains("getDC") && f.os.allocations == 0)
    }
    print("actual adapter: refusal \(kind.rawValue) — no frame")
}

@main
private struct Main {
    static func main() async throws {
        var cases = 0
        for codec in [false,true] { for watch in [false,true] {
            try await normal(codecFails: codec, watch: watch); cases += 1
            precondition(FixtureOS.world.liveAllocations == 0)
        }}
        for codec in [false,true] {
            try await normal(codecFails: codec, watch: codec, scaled: true);cases += 1
            precondition(FixtureOS.world.liveAllocations == 0)
        }
        for cause in Retreat.allCases {
            try await blockedRender(cause); cases += 1
            precondition(FixtureOS.world.liveAllocations == 0)
        }
        for deadline in [false,true] {
            try await preEntry(cancel: !deadline); cases += 1
            for phase in [FixtureBlock.metadata, .bits, .encode] {
                try await cancelledAtBoundary(phase, deadline: deadline); cases += 1
                precondition(FixtureOS.world.liveAllocations == 0)
            }
            try await cancelledAtBoundary(.encode, deadline: deadline, codecFailure: true); cases += 1
            precondition(FixtureOS.world.liveAllocations == 0)
        }
        await noRetainedWatchGraph();cases += 1
        await wrongWatchTarget();cases += 1
        for refusal in Refusal.allCases { await refuses(refusal); cases += 1; precondition(FixtureOS.world.liveAllocations == 0) }
        print("R12 actual WindowsCaptureGate/WindowsScreenSource Swift + generated fake WinSDK/C: \(cases) cases passed; zero live allocations, no live desktop or Windows qualification.")
    }
}
