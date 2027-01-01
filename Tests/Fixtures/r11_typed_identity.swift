import Foundation
import LumiereCore
import LumierePlatform

@main struct Checks {
    static func main() throws {
        let app = AppRef(bundleID: "test.fixture", name: "Fixture", pid: 7)
        let id = ElementID(rawValue: "runtime")
        let approved = ScreenElement(id: id, role: .checkbox, rawRole: "AXCheckBox", title: "Option",
            value: "0", frame: Rect(x: 10, y: 10, width: 80, height: 25), app: app)
        var checks = 0

        func accepts(_ pinned: ScreenElement, _ candidate: ScreenElement, id nativeID: String = id.rawValue) throws {
            try ReaderIdentity.verifyTypedMutationIdentity(approved: pinned, nativeID: nativeID, live: candidate)
            checks += 1
        }
        func refuses(_ pinned: ScreenElement, _ candidate: ScreenElement, id nativeID: String = id.rawValue) {
            do {
                try ReaderIdentity.verifyTypedMutationIdentity(approved: pinned, nativeID: nativeID, live: candidate)
                preconditionFailure("Recycled or changed target accepted")
            } catch { precondition(error as? InputDispatchRefusal == .windowChanged) }
            checks += 1
        }
        var live = approved
        live.value = "1"
        try accepts(approved, live)
        refuses(approved, live, id: "recycled")
        live.title = "Other"; refuses(approved, live)
        live = approved; live.role = .radio; refuses(approved, live)
        live = approved; live.frame = Rect(x: 200, y: 200, width: 80, height: 25); refuses(approved, live)
        live = approved; live.id = ElementID(rawValue: "another"); refuses(approved, live)
        live = approved; live.app = AppRef(name: "Other", pid: 8); refuses(approved, live)

        // Preserve the existing shared value-as-name rule. In particular an
        // unnamed cell's content is identity, not merely a selection state.
        let content: [ElementRole] = [.staticText, .link, .cell, .menuItem]
        for role in content {
            var pinned = approved
            pinned.role = role; pinned.rawRole = role.rawValue
            pinned.title = nil; pinned.label = nil; pinned.value = "A"
            var candidate = pinned
            try accepts(pinned, candidate)
            candidate.value = "B"; refuses(pinned, candidate)
            candidate.value = nil; refuses(pinned, candidate)
            var noValue = pinned; noValue.value = nil
            try accepts(noValue, noValue)
            refuses(noValue, pinned)
            candidate = pinned; candidate.value = " A "
            try accepts(pinned, candidate) // Existing normalization, not a new identity policy.
            pinned.title = "Named"; candidate = pinned; candidate.value = "B"
            try accepts(pinned, candidate) // Value is not name evidence when title already names it.
            candidate.title = "Different"; refuses(pinned, candidate)
            pinned.title = nil; pinned.label = "Named via label"; candidate = pinned; candidate.value = "B"
            try accepts(pinned, candidate)
            candidate.label = nil; refuses(pinned, candidate)
        }

        // Mutable state remains outside this identity comparison, even if a
        // control has no name. Its typed receipt/authority is separate.
        for role in [ElementRole.checkbox, .radio, .tab, .row, .textField, .textArea, .slider] {
            for named in [false, true] {
                var pinned = approved
                pinned.role = role; pinned.rawRole = role.rawValue
                pinned.title = named ? "Named control" : nil; pinned.label = nil
                pinned.value = "old state"
                var candidate = pinned; candidate.value = "new state"; candidate.isSelected.toggle()
                try accepts(pinned, candidate)
            }
        }
        print("\(checks) typed-identity checks passed against real Core/Platform, no desktop read.")
    }
}
