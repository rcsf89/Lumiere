import LumiereCore
import LumierePlatform

/// Media-specific, local numeric evidence. Never interprets an untyped field
/// value, a percentage, or a guessed increment as seconds.
enum BoundMediaProgressPolicy {
    static let maximumSteps = 12
    static let totalBudget = Duration.seconds(2)
    static let stepBudget = Duration.milliseconds(500)

    enum Observation: Equatable { case waiting, confirmed, invalid }

    static func valid(_ state: BoundMediaSliderState) -> Bool {
        state.handleGeneration != 0 && state.value.isFinite && state.minimum.isFinite &&
            state.maximum.isFinite && state.smallChange.isFinite && state.minimum >= 0 &&
            state.maximum <= 86_400 && state.maximum > state.minimum && state.maximum != 1 &&
            state.maximum != 100 && state.value >= state.minimum && state.value <= state.maximum &&
            state.smallChange >= 2 && state.smallChange <= state.maximum - state.minimum &&
            state.frame.minX.isFinite && state.frame.minY.isFinite &&
            state.frame.maxX.isFinite && state.frame.maxY.isFinite &&
            state.frame.size.width > 0 && state.frame.size.height > 0
    }

    static func sameDomain(_ before: BoundMediaSliderState, _ after: BoundMediaSliderState) -> Bool {
        valid(before) && valid(after) && before.sliderID == after.sliderID && before.window == after.window &&
            before.frame == after.frame && before.handleGeneration == after.handleGeneration &&
            before.minimum == after.minimum && before.maximum == after.maximum && before.smallChange == after.smallChange
    }

    /// The approved numeric range is interpreted as seconds only when it does
    /// not contradict an explicit current/total clock on that same snapshot.
    /// A native domain could instead be milliseconds or arbitrary ticks. The
    /// duration may round to a displayed whole second (<1s), and the approved
    /// current value may differ by the existing two-second reading tolerance.
    /// This is a contradiction veto, not affirmative proof of unknown units.
    static func agreesWithClock(_ state: BoundMediaSliderState, approvedValue: Double,
                                current: Int, total: Int) -> Bool {
        guard valid(state), approvedValue.isFinite,
              (state.minimum...state.maximum).contains(approvedValue),
              (1...86_400).contains(total), (0...total).contains(current) else { return false }
        let span = state.maximum - state.minimum
        let position = approvedValue - state.minimum
        return abs(span - Double(total)) < 1 && abs(position - Double(current)) <= 2
    }

    static func rawGoal(_ seconds: Int, in state: BoundMediaSliderState) -> Double? {
        guard valid(state), (0...86_400).contains(seconds) else { return nil }
        let goal = state.minimum + Double(seconds)
        return goal <= state.maximum ? goal : nil
    }

    static func reached(_ state: BoundMediaSliderState, goal: Double) -> Bool {
        valid(state) && state.value >= goal && state.value < goal + 1
    }

    static func nextTarget(from state: BoundMediaSliderState, goal: Double, forward: Bool) -> Double? {
        nextValue(state.value, state: state, goal: goal, forward: forward)
    }

    private static func nextValue(_ value: Double, state: BoundMediaSliderState,
                                  goal: Double, forward: Bool) -> Double? {
        guard valid(state), goal.isFinite, (state.minimum...state.maximum).contains(goal) else { return nil }
        let target = value + (forward ? state.smallChange : -state.smallChange)
        guard (state.minimum...state.maximum).contains(target) else { return nil }
        if forward { return target > value && target <= goal ? target : nil }
        return target < value && target >= goal ? target : nil
    }

    /// No exploratory step if the exact known increments cannot reach the
    /// requested second within the remaining budget. No corrective inverse.
    static func reachable(_ state: BoundMediaSliderState, goal: Double, forward: Bool, limit: Int) -> Bool {
        guard valid(state), (0...maximumSteps).contains(limit) else { return false }
        if reached(state, goal: goal) { return true }
        var value = state.value
        for _ in 0..<limit {
            guard let next = nextValue(value, state: state, goal: goal, forward: forward) else { return false }
            value = next
            if value >= goal && value < goal + 1 { return true }
        }
        return false
    }

    /// Natural playback may account for a subsecond forward drift during a
    /// receipt, not for a complete advertised step of at least two seconds.
    /// Reject large/opposite movements; do not infer an effect from a tick.
    static func observe(_ before: BoundMediaSliderState, _ after: BoundMediaSliderState,
                        target: Double, forward: Bool, elapsed: Duration) -> Observation {
        guard sameDomain(before, after), elapsed >= .zero, elapsed < stepBudget,
              nextTarget(from: before, goal: target, forward: forward) == target else { return .invalid }
        if after.value >= target && after.value <= target + 0.5 &&
            (forward ? after.value > before.value : after.value < before.value) { return .confirmed }
        if after.value >= before.value && after.value <= before.value + 0.5 { return .waiting }
        return .invalid
    }
}
