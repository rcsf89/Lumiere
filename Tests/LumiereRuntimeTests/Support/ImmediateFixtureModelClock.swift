@testable import LumiereRuntime

extension TurnRouterEngine {
    /// Explicitly opt a canned immediate or explicitly event-controlled model
    /// fixture out of wall time measured by the test runner. Only for tests
    /// whose model progress is not a timing contract. Never use for model
    /// timeout, latency or transport tests; other clocks/limits stay unchanged.
    func usingImmediateFixtureModelClock() -> TurnRouterEngine {
        var fixture = self
        fixture.textModelWaitClock = ManualWaitClock().waitClock
        return fixture
    }
}
