import Foundation
import Dispatch

/// Exactly one synchronous protected-window render process-wide. The slot is
/// distinct from both UIA lanes and the optional sampler's logical lifetime.
/// No worker is created just by opening the session. A late render can retire
/// its own resources, but cannot lend a second render slot to another turn.
enum WindowsScopedRenderLane {
    static let shared = WindowsSnapshotReadLane(runtime: .live(label: "lumiere.windows.scoped-render"))

    struct Checks: Sendable {
        fileprivate let worker: WindowsSnapshotReadLane.WorkerPermit
        fileprivate let original: @Sendable () throws -> Void
        fileprivate let scope: @Sendable (() throws -> Void) throws -> Void

        /// Cheap check, including the original GUI/live-watch admission and
        /// this caller's cancellation/deadline. Never derive it from a new task.
        func verifyLifetime() throws {
            try worker.verify(); try original(); try worker.verify()
        }

        /// Native metadata queries may delay and/or invalidate permission.
        /// Pass the exact fence into the metadata sequence as well: after a
        /// blocked lookup, a retired worker must not begin its next lookup.
        func verifyScope() throws {
            try verifyLifetime(); try scope(verifyLifetime); try verifyLifetime()
        }
    }

    /// All native resource creation/use/cleanup stays inside one synchronous
    /// closure on this worker. Only the finished Sendable value can cross back.
    static func render<Value: Sendable>(within budget: DispatchTimeInterval = .seconds(2),
            lane: WindowsSnapshotReadLane = shared,
            original: @escaping @Sendable () throws -> Void,
            scope: @escaping @Sendable (() throws -> Void) throws -> Void,
            body: @escaping @Sendable (Checks) throws -> Value) async throws -> Value {
        try original()
        let output = try await lane.readFenced(within: budget) { worker in
            let checks = Checks(worker: worker, original: original, scope: scope)
            try checks.verifyScope()
            let value = try body(checks)
            try checks.verifyScope()
            return value
        }
        try Task.checkCancellation()
        try original()
        return output
    }
}
