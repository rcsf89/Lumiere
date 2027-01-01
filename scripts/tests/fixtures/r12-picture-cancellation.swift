// Stand-alone comparison of the former unstructured optional picture task with
// the actual new ObserverPictureTask owner and the same cancellation wrapper.
// This models a blocked child and unrelated metadata wait; no real source.
import Foundation

private final class Signal: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false
    private var waiter: CheckedContinuation<Void, Never>?
    // Deliberately non-cooperative: waiting does not observe Task cancellation.
    func wait() async {
        await withCheckedContinuation { continuation in
            let immediate = lock.withLock {
                guard !fired else { return true }
                precondition(waiter == nil); waiter = continuation; return false
            }
            if immediate { continuation.resume() }
        }
    }
    func fire() {
        let pending = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            fired = true
            defer { waiter = nil }
            return waiter
        }
        pending?.resume()
    }
}
private enum Local { @TaskLocal static var marker = 0 }
private final class Rig: @unchecked Sendable {
    let childEntered = Signal(), parentWaiting = Signal(), childRelease = Signal(), parentRelease = Signal()
    private let lock = NSLock()
    private var cancellations = 0, reads = 0, local = 0
    var receipt: (Int, Int, Int) { lock.withLock{ (cancellations,reads,local) } }
    func picture(ignoreCancel: Bool = false) async -> Int? {
        await withTaskCancellationHandler {
            lock.withLock { local = Local.marker }
            childEntered.fire(); await childRelease.wait()
            if !Task.isCancelled { lock.withLock { reads += 1 } }
            // Some platform sources can ignore cancellation entirely.
            return !Task.isCancelled || ignoreCancel ? 83 : nil
        } onCancel: { self.lock.withLock { self.cancellations += 1 } }
    }
}

private func scenario(fixed: Bool, parentAwaitsPicture: Bool) async {
    let rig = Rig(); let owner = ObserverPictureTask<Int>()
    let parent = Task { () -> Int? in
        await Local.$marker.withValue(37) {
            if fixed {
                return await withTaskCancellationHandler {
                    let picture = owner.start { await rig.picture() }
                    defer { owner.cancel() }
                    rig.parentWaiting.fire()
                    if !parentAwaitsPicture { await rig.parentRelease.wait() }
                    let value = await picture?.value
                    return Task.isCancelled ? nil : value
                } onCancel: { owner.cancel() }
            } else {
                // Control: old defer-only ownership, like the former
                // captureSnapshotBody. Parent cancellation need not cancel Task.
                let picture = Task { await rig.picture() }
                defer { picture.cancel() }
                rig.parentWaiting.fire()
                if !parentAwaitsPicture { await rig.parentRelease.wait() }
                let value = await picture.value
                return Task.isCancelled ? nil : value
            }
        }
    }
    await rig.parentWaiting.wait(); await rig.childEntered.wait()
    parent.cancel()
    // The parent is still held by its metadata or picture await. Only the new
    // wrapper has delivered cancellation of the exact old child at this point.
    precondition(rig.receipt.0 == (fixed ? 1 : 0))
    rig.childRelease.fire()
    rig.parentRelease.fire()
    let value = await parent.value
    precondition(value == nil && rig.receipt.1 == (fixed ? 0 : 1) && rig.receipt.2 == 37)
    print("\(fixed ? "new" : "old") ownership, parent awaiting \(parentAwaitsPicture ? "picture" : "unrelated read"): child cancellation delivered pre-release=\(fixed), late synthetic reads=\(rig.receipt.1)")
}

private func controls() async {
    let retired = ObserverPictureTask<Int>();retired.cancel()
    precondition(retired.start { preconditionFailure("retired owner started a child") } == nil)
    let completed = ObserverPictureTask<Int>()
    let value = await Local.$marker.withValue(91) {
        await completed.start { Local.marker }?.value
    }
    precondition(value == 91)
    precondition(completed.start { preconditionFailure("same owner started twice") } == nil)
    completed.cancel();precondition(completed.start { 99 } == nil)
    let failure = ObserverPictureTask<Int>()
    let failed = await failure.start { nil }?.value
    precondition(failed == nil);failure.cancel()
    let fresh = ObserverPictureTask<Int>()
    let repeated = await fresh.start { 77 }?.value
    precondition(repeated == 77);fresh.cancel()
    let stubborn = Rig(), owner = ObserverPictureTask<Int>()
    let child = owner.start { await stubborn.picture(ignoreCancel: true) }!
    await stubborn.childEntered.wait();owner.cancel();stubborn.childRelease.fire()
    let stale = await child.value
    precondition(stale == nil && stubborn.receipt.0 == 1 && stubborn.receipt.1 == 0)
    print("six control scenarios: retired-before-registration, completed/TaskLocal, duplicate, failed, independently repeated, noncooperative late value discarded")
}
@main private struct Main {
    static func main() async {
        for fixed in [false,true] { for awaits in [false,true] { await scenario(fixed:fixed,parentAwaitsPicture:awaits) } }
        await controls()
        print("10 picture-task ownership/control scenarios passed (synthetic only).")
    }
}
