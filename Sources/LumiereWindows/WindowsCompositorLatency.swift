import Foundation

/// Native compositor submission only, in milliseconds on the one QPC clock.
/// No raw native timestamps, prompt, screenshot or admission ID is returned.
public struct WindowsCompositorLatency: Sendable, Equatable {
    public let enabled: Bool
    public let retained: UInt32
    public let observed: UInt32
    public var notObserved: UInt32 { retained - observed }
    public let p50Ms: Double?
    public let p95Ms: Double?

    init?(enabled: UInt32, retained: UInt32, observed: UInt32, notObserved: UInt32, p50Ms: Double, p95Ms: Double) {
        guard enabled <= 1, retained <= 128, observed <= retained, notObserved == retained - observed,
              enabled != 0 || retained == 0 else { return nil }
        if observed != 0 {
            guard p50Ms.isFinite, p95Ms.isFinite, p50Ms >= 0, p95Ms >= p50Ms else { return nil }
        } else {
            guard p50Ms == 0, p95Ms == 0 else { return nil }
        }
        self.enabled = enabled == 1
        self.retained = retained
        self.observed = observed
        self.p50Ms = observed == 0 ? nil : p50Ms
        self.p95Ms = observed == 0 ? nil : p95Ms
    }
}
