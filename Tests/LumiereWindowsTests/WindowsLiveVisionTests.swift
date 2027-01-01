import Foundation
import Testing
import LumiereCore
@testable import LumiereWindows

@Suite("Window-bound opt-in visual change hints (synthetic only)")
struct WindowsLiveVisionTests {
    private static let scope = WindowCaptureIdentity(pid: 7, token: 9, frame: Rect(x: 0, y: 1, width: 20, height: 24))
    private static let proof = VerifiedWindowCapture(window: scope, generation: 4)
    private final class State: @unchecked Sendable {
        private let lock = NSLock()
        private var valid = true, count = 0, changes = 0
        var allowed: Bool { lock.withLock { valid } }
        var stats: [Int] { lock.withLock { [count, changes] } }
        func revoke() { lock.withLock { valid = false } }
        func sample(_ sequence: [UInt8]) -> WindowsVisualStamp? {
            lock.withLock {
                defer { count += 1 }
                return WindowsVisualStamp(Data([sequence[count % sequence.count]]))
            }
        }
        func changed() { lock.withLock { changes += 1 } }
    }
    private func pass(_ state: State, interested: Bool = true) -> WindowsLiveVisionPass {
        WindowsLiveVisionPass(proof: Self.proof, authorized: { state.allowed },
            interested: { interested }, changed: { if $0() { state.changed() } })
    }

    @Test func commandRequiresTypedPrefixAndContent() {
        #expect(WindowsLiveVisionCommand.parse("onde está o botão?") == nil)
        #expect(WindowsLiveVisionCommand.parse("/version") == nil)
        #expect(WindowsLiveVisionCommand.parse("/WATCH select text") == .request("select text"))
        #expect(WindowsLiveVisionCommand.parse("/ver Guardar") == .request("Guardar"))
        for bad in ["/ver", "/watch   ", "/ver: click", "/ver /guia X", "/watch abc\ndef", "\t/ver A", "/ver A\n"] {
            #expect(WindowsLiveVisionCommand.parse(bad) == .invalid)
        }
    }

    @Test func restoresNoPermissionsAcrossRunsAndDropsStaleProofs() {
        let state = State(), other = State()
        let live = pass(state), second = pass(other)
        #expect(WindowsLiveVisionPass.permits(Self.proof, in: nil))
        #expect(!WindowsLiveVisionPass.permits(Self.proof, in: live))
        #expect(!WindowsLiveVisionPass.permits(live.proof, in: nil))
        #expect(!WindowsLiveVisionPass.permits(live.proof, in: second))
        #expect(WindowsLiveVisionPass.permits(live.proof, in: live))
        let wrongWindow = WindowCaptureIdentity(pid: 7, token: 8, frame: Self.scope.frame)
        for proof in [VerifiedWindowCapture(window: Self.scope, generation: 5, visualRequest: live.proof.visualRequest),
                      VerifiedWindowCapture(window: wrongWindow, generation: 4, visualRequest: live.proof.visualRequest),
                      VerifiedWindowCapture(window: .init(pid: 8, token: 9, frame: Self.scope.frame), generation: 4, visualRequest: live.proof.visualRequest),
                      VerifiedWindowCapture(window: .init(pid: 7, token: 9, frame: .init(x: 1, y: 1, width: 20, height: 24)), generation: 4, visualRequest: live.proof.visualRequest)] {
            #expect(!WindowsLiveVisionPass.permits(proof, in: live))
        }
        state.revoke()
        #expect(!WindowsLiveVisionPass.permits(live.proof, in: live))
        second.stop()
        #expect(!WindowsLiveVisionPass.permits(second.proof, in: second))
    }

    @Test func fiveSequentialSamplesNoRepeatForIdenticalImagesNoSecondWorker() async throws {
        let state = State(), live = pass(state), slot = WindowsVisualSampleSlot()
        let initial = try #require(WindowsVisualStamp(Data([1])))
        let candidate = live.begin(baseline: initial, sample: {
            state.sample([1, 2, 2, 3, 3])
        }, pause: {}, slot: slot)
        let worker = try #require(candidate)
        await worker.value
        #expect(state.stats == [5, 2])
        #expect(live.begin(baseline: initial, sample: { state.sample([0]) }, pause: {}, slot: slot) == nil)
        #expect(slot.acquire())
        slot.release()
    }

    @Test func noCaptureForIdleOrBusyAndNoDeliveryAfterRevocation() async throws {
        let baseline = try #require(WindowsVisualStamp(Data([0])))
        let state = State(), slot = WindowsVisualSampleSlot()
        let idle = pass(state, interested: false)
        let candidate = idle.begin(baseline: baseline, sample: { state.sample([1]) }, pause: {}, slot: slot)
        let worker = try #require(candidate)
        await worker.value
        #expect(state.stats == [0, 0])
        let busy = pass(state)
        #expect(slot.acquire())
        #expect(busy.begin(baseline: baseline, sample: { state.sample([1]) }, pause: {}, slot: slot) == nil)
        slot.release()
        let revoked = pass(state)
        let lateCandidate = revoked.begin(baseline: baseline, sample: {
            let stamp = state.sample([1])
            state.revoke()
            return stamp
        }, pause: {}, slot: slot)
        let late = try #require(lateCandidate)
        await late.value
        #expect(state.stats == [1, 0])
    }

    private actor Suspension {
        private var reached = false
        private var entered: CheckedContinuation<Void, Never>?
        private var released: CheckedContinuation<Void, Never>?
        func arriveAndWait() async {
            reached = true
            entered?.resume(); entered = nil
            await withCheckedContinuation { released = $0 }
        }
        func waitUntilEntered() async {
            if reached { return }
            await withCheckedContinuation { entered = $0 }
        }
        func unblock() { released?.resume(); released = nil }
    }

    @Test func stopDoesNotWaitForStuckNativeSampleOrLendItsSlot() async throws {
        let state = State(), live = pass(state), second = pass(state)
        let baseline = try #require(WindowsVisualStamp(Data([0])))
        let blocker = Suspension(), slot = WindowsVisualSampleSlot()
        let candidate = live.begin(baseline: baseline, sample: {
            await blocker.arriveAndWait() // intentionally ignores cancellation, like a stuck native handle
            return state.sample([1])
        }, pause: {}, slot: slot)
        let worker = try #require(candidate)
        await blocker.waitUntilEntered()
        live.stop()
        #expect(!WindowsLiveVisionPass.permits(live.proof, in: live))
        #expect(second.begin(baseline: baseline, sample: { state.sample([1]) }, pause: {}, slot: slot) == nil)
        await blocker.unblock()
        await worker.value
        #expect(state.stats == [1, 0])
        #expect(slot.acquire())
        slot.release()
    }

    @Test func cancellingInnerManagedTurnFencesSampleBeforeOuterWaitReturns() async throws {
        let state = State(), live = pass(state)
        let clock = Suspension(), native = Suspension(), slot = WindowsVisualSampleSlot()
        let baseline = try #require(WindowsVisualStamp(Data([0])))
        let sample = live.begin(baseline: baseline, sample: {
            await native.arriveAndWait()
            return state.sample([1])
        }, pause: {}, slot: slot)
        let worker = try #require(sample)
        // The waiting caller is NOT cancelled, just the inner root. Both callbacks
        // below intentionally ignore cooperative cancellation until released.
        let root = RequestVisualLifetime.$onRetire.withValue({ live.stop() }) {
            Task { await RequestVisualLifetime.duringManagedTurn { await clock.arriveAndWait() } }
        }
        await clock.waitUntilEntered()
        await native.waitUntilEntered()
        root.cancel()
        #expect(!WindowsLiveVisionPass.permits(live.proof, in: live))
        #expect(!slot.acquire())
        await native.unblock()
        await worker.value
        #expect(state.stats == [1, 0])
        await clock.unblock()
        await root.value
    }

    @Test func requestProofIsNeverEncoded() throws {
        let live = pass(State())
        var frame = ScreenFrame(id: 1, display: DisplayID(rawValue: 1), capturedAt: Date(timeIntervalSince1970: 0),
            frameInPoints: Self.scope.frame, scale: 1,
            image: ImagePayload(data: Data([7]), mimeType: "image/png", pixelWidth: 1, pixelHeight: 1))
        frame.verifiedWindowCapture = live.proof
        let serialized = try JSONEncoder().encode(frame)
        let json = String(decoding: serialized, as: UTF8.self)
        #expect(!json.contains("visualRequest"))
        #expect(!json.contains("verifiedWindowCapture"))
        #expect(try JSONDecoder().decode(ScreenFrame.self, from: serialized).verifiedWindowCapture == nil)
    }

    @Test func refusesEmptyAndOversizedSyntheticData() {
        #expect(WindowsVisualStamp(Data()) == nil)
        #expect(WindowsVisualStamp(Data(repeating: 0, count: 2 * 1024 * 1024 + 1)) == nil)
    }
    @Test func contiguousDigestPreservesOriginalBytesAndSubdataSemantics() throws {
        for bytes in [Data([0]), Data([7,255,1,0]), Data((0..<65_539).map { UInt8(truncatingIfNeeded: $0*73) })] {
            let stamp = try #require(WindowsVisualStamp(bytes))
            let old = bytes.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
            #expect(stamp.count == bytes.count && stamp.fingerprint == old)
        }
        let source = Data([91,7,255,0,5])
        let slice = source[1..<4]
        let stamp = try #require(WindowsVisualStamp(slice))
        #expect(stamp == WindowsVisualStamp(Data([7,255,0])))
    }

}
