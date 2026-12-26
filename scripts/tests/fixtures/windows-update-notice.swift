// Build with the production WindowsUpdateNoticePolicy.swift only. No UI, engine,
// file system, third-party fixtures or network access from the fixture.
@main
enum UpdateNoticeFixture {
    static func main() {
        typealias Policy = WindowsUpdateNoticePolicy<Int>
        var p = Policy()
        var checks = 0
        func check(_ value: Bool, _ why: String) {
            precondition(value, why)
            checks += 1
        }
        let idle = Policy.Activity(dictating: false, acting: false, confirming: false)
        p.evaluated(1)
        check(p.visibleNotice == nil, "Unknown activity")
        for mask in 1...7 {
            p.activity = .init(dictating: mask & 1 != 0, acting: mask & 2 != 0, confirming: mask & 4 != 0)
            check(p.visibleNotice == nil, "Busy combinations")
            check(p.reviewDetails(for: 1) == nil, "Busy review")
        }
        p.activity = idle
        check(p.visibleNotice == .available, "Idle")
        p.later(for: 2)
        check(p.visibleNotice == .available, "Stale Later")
        p.later(for: 1)
        p.evaluated(nil)
        p.evaluated(1)
        p.activity = nil
        p.activity = idle
        check(p.visibleNotice == nil, "Later survives duplicate, withdrawal, re-offer and idle")
        p.activity = .init(dictating: false, acting: false, confirming: true)
        p.revisitFromSettings(for: 1)
        p.activity = idle
        check(p.visibleNotice == nil, "Busy revisit does not lift Later")
        p.revisitFromSettings(for: 1)
        guard let old = p.reviewDetails(for: 1) else { fatalError("Expected first review") }
        p.evaluated(2)
        p.evaluated(1)
        guard let current = p.reviewDetails(for: 1) else { fatalError("Expected fresh review") }
        p.finish(old, outcome: .transferFailed)
        check(p.visibleNotice == nil, "Stale callback for the same identity")
        p.activity = .init(dictating: true, acting: false, confirming: false)
        p.finish(current, outcome: .transferFailed)
        check(p.visibleNotice == nil, "Failure cannot interrupt dictation")
        p.activity = idle
        p.evaluated(1)
        check(p.visibleNotice == .recovery, "Recovery is not an automatic retry")
        p.later(for: 1)
        check(p.visibleNotice == nil, "Later also suppresses recovery")
        p.revisitFromSettings(for: 1)
        check(p.visibleNotice == .recovery, "Revisit reopens recovery, not a transfer")
        guard let retry = p.reviewDetails(for: 1) else { fatalError("Expected recovery review") }
        p.finish(current, outcome: .handled)
        p.finish(retry, outcome: .closed)
        check(p.visibleNotice == nil, "Closing details is not approval")
        p.revisitFromSettings(for: 1)
        guard let final = p.reviewDetails(for: 1) else { fatalError("Expected explicit revisit") }
        p.finish(final, outcome: .handled)
        p.finish(final, outcome: .transferFailed)
        check(p.visibleNotice == nil, "Late duplicate cannot re-open a completed review")
        p.evaluated(nil)
        check(p.reviewDetails(for: 1) == nil, "Withdrawal")
        print("PASS \(checks) local update notice assertions")
    }
}
