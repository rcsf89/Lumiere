import LumiereCore
import LumierePlatform

@main
struct Fixture {
    static func main() {
        let bar = ElementID(rawValue: "media-bar")
        let frame = Rect(x: 20, y: 100, width: 300, height: 5)
        let window = WindowCaptureIdentity(pid: 11, token: 7, frame: Rect(x: 0, y: 0, width: 640, height: 480))
        func state(_ value: Double = 60, minimum: Double = 0, maximum: Double = 300,
                   step: Double = 5, generation: UInt64 = 1, id: ElementID = bar,
                   scope: WindowCaptureIdentity = window, bounds: Rect = frame) -> BoundMediaSliderState {
            BoundMediaSliderState(sliderID: id, window: scope, frame: bounds, value: value,
                minimum: minimum, maximum: maximum, smallChange: step, handleGeneration: generation)
        }
        var count = 0
        func check(_ condition: @autoclosure () -> Bool) { precondition(condition()); count += 1 }
        let before = state()
        let p = BoundMediaProgressPolicy.self
        check(p.valid(before)); check(!p.valid(state(.nan))); check(!p.valid(state(maximum: .infinity)))
        check(!p.valid(state(maximum: 100))); check(!p.valid(state(step: 1))); check(!p.valid(state(generation: 0)))
        check(!p.valid(state(bounds: Rect(x: .infinity, y: 100, width: 300, height: 5))))
        check(p.rawGoal(70, in: before) == 70); check(p.rawGoal(Int.max, in: before) == nil)
        check(p.agreesWithClock(before, approvedValue: 60, current: 60, total: 300))
        check(p.agreesWithClock(before, approvedValue: 60, current: 58, total: 300))
        check(!p.agreesWithClock(before, approvedValue: 60, current: 57, total: 300))
        check(p.agreesWithClock(state(maximum: 300.75), approvedValue: 60.5, current: 60, total: 300))
        check(!p.agreesWithClock(state(maximum: 301), approvedValue: 60, current: 60, total: 300))
        check(p.agreesWithClock(state(minimum: 10, maximum: 310), approvedValue: 60, current: 50, total: 300))
        check(!p.agreesWithClock(state(maximum: 60_000), approvedValue: 60, current: 0, total: 60))
        check(!p.agreesWithClock(before, approvedValue: 60, current: 0, total: 300))
        check(!p.agreesWithClock(before, approvedValue: .nan, current: 60, total: 300))
        check(!p.agreesWithClock(before, approvedValue: .infinity, current: 60, total: 300))
        check(!p.agreesWithClock(before, approvedValue: -1, current: 0, total: 300))
        check(!p.agreesWithClock(before, approvedValue: 301, current: 300, total: 300))
        check(!p.agreesWithClock(before, approvedValue: 60, current: Int.max, total: 300))
        check(!p.agreesWithClock(before, approvedValue: 60, current: 60, total: Int.max))
        check(!p.agreesWithClock(before, approvedValue: 60, current: -1, total: 300))
        check(!p.agreesWithClock(before, approvedValue: 60, current: 0, total: 0))
        check(p.rawGoal(70, in: state(minimum: 10)) == 80); check(p.rawGoal(301, in: before) == nil)
        check(p.reached(before, goal: 60)); check(!p.reached(before, goal: 61))
        check(p.reachable(before, goal: 70, forward: true, limit: 2)); check(!p.reachable(before, goal: 70, forward: true, limit: 1))
        check(!p.reachable(before, goal: 63, forward: true, limit: 12)); check(!p.reachable(before, goal: 130, forward: true, limit: 12))
        check(p.reachable(before, goal: 120, forward: true, limit: 12)); check(!p.reachable(before, goal: 120, forward: true, limit: 13))
        check(p.reachable(before, goal: 50, forward: false, limit: 2)); check(!p.reachable(before, goal: 57, forward: false, limit: 12))
        check(p.nextTarget(from: before, goal: 70, forward: true) == 65); check(p.nextTarget(from: before, goal: 63, forward: true) == nil)
        check(p.nextTarget(from: before, goal: 50, forward: false) == 55); check(p.nextTarget(from: before, goal: 57, forward: false) == nil)
        func observed(_ after: BoundMediaSliderState, elapsed: Duration = .milliseconds(100)) -> BoundMediaProgressPolicy.Observation {
            p.observe(before, after, target: 65, forward: true, elapsed: elapsed)
        }
        check(observed(state(65)) == .confirmed); check(observed(state(65.5)) == .confirmed)
        check(observed(state(60)) == .waiting); check(observed(state(60.25)) == .waiting)
        check(observed(state(64.9)) == .invalid); check(observed(state(65.6)) == .invalid)
        check(observed(state(59)) == .invalid); check(observed(state(65, generation: 2)) == .invalid)
        check(observed(state(65, id: ElementID(rawValue: "other"))) == .invalid)
        check(observed(state(65, scope: WindowCaptureIdentity(pid: 11, token: 8, frame: window.frame))) == .invalid)
        check(observed(state(65, bounds: Rect(x: 21, y: 100, width: 300, height: 5))) == .invalid)
        check(observed(state(65, maximum: 301)) == .invalid); check(observed(state(65, step: 6)) == .invalid)
        check(observed(state(65), elapsed: .milliseconds(500)) == .invalid)
        check(observed(state(65), elapsed: .milliseconds(-1)) == .invalid)
        check(p.observe(before, state(55.25), target: 55, forward: false, elapsed: .milliseconds(100)) == .confirmed)
        check(p.observe(before, state(54.5), target: 55, forward: false, elapsed: .milliseconds(100)) == .invalid)
        print("typed media policy: \(count) portable Swift assertions passed")
        count = 0
        let maxHours = Int.max / 3600
        let adjacent = ActualMediaClock.timePair("\(maxHours) hours of \(Int.max) seconds")
        check(adjacent?.current == maxHours * 3600 && adjacent?.total == Int.max)
        check(ActualMediaClock.timePair("\(maxHours + 1) hours of \(Int.max) seconds") == nil)
        check(ActualMediaClock.timePair("\(Int.max) seconds and 1 second of \(Int.max) seconds") == nil)
        let ordinary = ActualMediaClock.timePair("one minute and two seconds of five minutes")
        check(ordinary?.current == 62 && ordinary?.total == 300)
        let explicit = ActualMediaClock.timePair("0:00 / 1:00")
        check(explicit?.current == 0 && explicit?.total == 60)
        check(ActualMediaClock.timePair("not a clock") == nil)
        print("media clock parser: \(count) extracted Swift assertions passed")
        count = 0
        var slider = ScreenElement(id: bar, role: .slider, rawRole: "AXSlider", title: "Seek", frame: frame)
        let identity = ActualMediaIdentityInputs.mediaIdentityInputs
        check(identity(slider)?.name == Array("Seek".utf16))
        check(identity(slider)?.compareHelp == 0 && identity(slider)?.help.isEmpty == true)
        slider.help = "Seek the media"; check(identity(slider)?.help == Array("Seek the media".utf16))
        check(identity(slider)?.compareHelp == 1)
        slider.title = nil; check(identity(slider)?.name.isEmpty == true && identity(slider)?.compareHelp == 1)
        slider.title = "   "; check(identity(slider)?.name == Array("   ".utf16))
        slider.help = "  "; check(identity(slider) == nil)
        slider.help = nil; check(identity(slider) == nil)
        slider.title = "\u{00a0}"; check(identity(slider) == nil)
        slider.title = "Seek\u{0}Other"; check(identity(slider) == nil)
        slider.title = "Seek"; slider.help = "help\u{0}"; check(identity(slider) == nil)
        slider.help = nil; slider.title = String(repeating: "a", count: 16_385); check(identity(slider) == nil)
        slider.title = String(repeating: "🟊", count: 4096); check(identity(slider)?.name.count == 8192)
        slider.title = String(repeating: "🟊", count: 4097); check(identity(slider) == nil)
        slider.title = "Seek"; slider.help = String(repeating: "x", count: 16_385); check(identity(slider) == nil)
        slider.help = nil; slider.label = "not native Windows label"; check(identity(slider) == nil)
        slider.label = nil; slider.placeholder = "wrong role metadata"; check(identity(slider) == nil)
        slider.placeholder = nil; slider.subrole = "AXApplicationDialog"; check(identity(slider) == nil)
        slider.subrole = nil; slider.rawRole = "AXIncrementor"; check(identity(slider) == nil)
        slider.rawRole = "AXSlider"; slider.role = .other; check(identity(slider) == nil)
        print("typed media identity: \(count) extracted Swift input assertions passed")
    }
}
