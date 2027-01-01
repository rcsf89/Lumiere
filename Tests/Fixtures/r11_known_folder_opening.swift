import Foundation
import LumiereCore
import LumierePlatform

private final class Counts: @unchecked Sendable {
    private let lock = NSLock()
    private var values = [0, 0, 0]
    func increment(_ index: Int) { lock.withLock { values[index] += 1 } }
    func snapshot() -> [Int] { lock.withLock { values } }
}
// Retains the old session generation/revision; a successor may be ready while
// this exact request is permanently stale. Production uses the existing hub
// lease and per-session boundary; this fixture exercises the orchestration.
private final class Admission: @unchecked Sendable {
    private let lock = NSLock()
    private var originalActive = true
    private var physicalRevision = 0
    var current: Bool { lock.withLock { originalActive && physicalRevision == 0 } }
    func lockThenUnlock() { lock.withLock { originalActive = false } }
    func userInput() { lock.withLock { physicalRevision += 1 } }
}
private enum Fault: Error { case synthetic }
private struct Scenario: Sendable {
    var folder: KnownSystemFolder = .downloads
    var initial: WindowsKnownFolderOpening.Location = .different
    var initialValid = true
    var invalidInitialIdentity = false
    var dispatch: WindowsKnownFolderOpening.Dispatch = .accepted
    var result: WindowsKnownFolderOpening.Location? = .requested
    var observedValid = true
    var wrongPID = false
    var invalidObservedIdentity = false
    var prepThrows = false
    var readThrows = false
    var stopBeforeDispatch = false
    var stopAfterDispatch = false
    var stopBeforeProof = false
    var lockBeforePrepare = false
    var lockDuringPrepare = false
    var inputDuringPrepare = false
    var lockAfterDispatch = false
    var inputBeforeProof = false
    var expected: KnownFolderOpenResult
    var counts: [Int]
}

@main
struct KnownFolderSmoke {
    static func main() async {
        let initial = WindowCaptureIdentity(pid: 7, token: 42, frame: Rect(x: 0, y: 0, width: 100, height: 100))
        let observed = WindowCaptureIdentity(pid: 9, token: 45, frame: initial.frame)
        let app = AppRef(bundleID: nil, name: "explorer", pid: 9)
        let good = KnownFolderOpenResult.confirmed(application: app, window: observed)
        let scenarios: [Scenario] = [
            .init(folder: .applications, expected: .unsupported, counts: [0, 0, 0]),
            .init(initial: .requested, expected: .alreadyOpen, counts: [1, 0, 0]),
            .init(initial: .unavailable, expected: .notSent, counts: [1, 0, 0]),
            .init(initial: .requested, initialValid: false, expected: .notSent, counts: [1, 0, 0]),
            .init(initialValid: false, expected: .notSent, counts: [1, 0, 0]),
            .init(invalidInitialIdentity: true, expected: .notSent, counts: [1, 0, 0]),
            .init(prepThrows: true, expected: .notSent, counts: [1, 0, 0]),
            .init(stopBeforeDispatch: true, expected: .notSent, counts: [1, 0, 0]),
            .init(dispatch: .notSent, expected: .notSent, counts: [1, 1, 0]),
            .init(dispatch: .unknownAfterDispatch, expected: .unconfirmed, counts: [1, 1, 0]),
            .init(result: nil, expected: .unconfirmed, counts: [1, 1, 1]),
            .init(result: .different, expected: .unconfirmed, counts: [1, 1, 1]),
            .init(result: .unavailable, expected: .unconfirmed, counts: [1, 1, 1]),
            .init(observedValid: false, expected: .unconfirmed, counts: [1, 1, 1]),
            .init(wrongPID: true, expected: .unconfirmed, counts: [1, 1, 1]),
            .init(invalidObservedIdentity: true, expected: .unconfirmed, counts: [1, 1, 1]),
            .init(readThrows: true, expected: .unconfirmed, counts: [1, 1, 1]),
            .init(stopAfterDispatch: true, expected: .unconfirmed, counts: [1, 1, 0]),
            .init(stopBeforeProof: true, expected: .unconfirmed, counts: [1, 1, 1]),
            .init(lockBeforePrepare: true, expected: .notSent, counts: [0, 0, 0]),
            .init(lockDuringPrepare: true, expected: .notSent, counts: [1, 0, 0]),
            .init(inputDuringPrepare: true, expected: .notSent, counts: [1, 0, 0]),
            .init(initial: .requested, inputDuringPrepare: true, expected: .notSent, counts: [1, 0, 0]),
            .init(lockAfterDispatch: true, expected: .unconfirmed, counts: [1, 1, 0]),
            .init(inputBeforeProof: true, expected: .unconfirmed, counts: [1, 1, 1]),
            .init(expected: good, counts: [1, 1, 1])
        ]
        for (index, scenario) in scenarios.enumerated() {
            let counts = Counts(), admission = Admission()
            if scenario.lockBeforePrepare { admission.lockThenUnlock() }
            let task = Task {
                await WindowsKnownFolderOpening.run(folder: scenario.folder, admissionCurrent: { admission.current }, prepare: {
                    counts.increment(0)
                    if scenario.prepThrows { throw Fault.synthetic }
                    if scenario.lockDuringPrepare { admission.lockThenUnlock() }
                    if scenario.inputDuringPrepare { admission.userInput() }
                    if scenario.stopBeforeDispatch { withUnsafeCurrentTask { $0?.cancel() } }
                    let stamp = scenario.invalidInitialIdentity
                        ? WindowCaptureIdentity(pid: 0, token: 0, frame: initial.frame) : initial
                    return .init(proof: 123, initialWindow: stamp, location: scenario.initial)
                }, validateInitial: { $0 == initial && scenario.initialValid }, dispatchOnce: { _ in
                    counts.increment(1)
                    if scenario.lockAfterDispatch { admission.lockThenUnlock() }
                    if scenario.stopAfterDispatch { withUnsafeCurrentTask { $0?.cancel() } }
                    return scenario.dispatch
                }, observeAfter: { proof in
                    counts.increment(2)
                    if scenario.inputBeforeProof { admission.userInput() }
                    precondition(proof == 123)
                    if scenario.readThrows { throw Fault.synthetic }
                    if scenario.stopBeforeProof { withUnsafeCurrentTask { $0?.cancel() } }
                    guard let location = scenario.result else { return nil }
                    let stamp = scenario.invalidObservedIdentity
                        ? WindowCaptureIdentity(pid: 9, token: 0, frame: observed.frame) : observed
                    return .init(location: location, window: stamp,
                        application: scenario.wrongPID ? AppRef(bundleID: nil, name: "explorer", pid: 5) : app)
                }, validateObserved: { $0 == observed && scenario.observedValid })
            }
            let answer = await task.value
            precondition(answer == scenario.expected, "scenario \(index) returned \(answer)")
            precondition(counts.snapshot() == scenario.counts, "scenario \(index): wrong number of attempts")
        }
        print("\(scenarios.count) Swift known folder receipt scenarios passed")
    }
}
