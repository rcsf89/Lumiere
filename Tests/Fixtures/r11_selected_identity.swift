import Foundation
import LumiereCore
import LumierePlatform
import CWinUIA

@main struct Checks {
    static func main() async throws {
        let app = AppRef(name: "Fixture", pid: 7)
        let window = WindowCaptureIdentity(pid: app.pid, token: 9, frame: Rect(x: 0, y: 0, width: 640, height: 480))
        let cell = ScreenElement(id: ElementID(rawValue: "cell"), role: .cell, rawRole: "AXCell", value: "A",
                                 frame: Rect(x: 10, y: 10, width: 100, height: 25), app: app)
        let expected = BoundSelectionState(selected: true, handleGeneration: 18, nativeType: 16)
        let reader = ReaderIdentity()
        var checks = 0
        func check(_ result: Bool) { precondition(result); checks += 1 }
        let prepared = ReaderIdentity.selectedIdentityInputs(cell)
        check(prepared?.name == [] && prepared?.help == [] && prepared?.value == [65] && prepared?.compareHelp == 1 && prepared?.compareValue == 1)
        var named = cell; named.title = "Name"; named.value = "Never read named value"
        let n = ReaderIdentity.selectedIdentityInputs(named)
        check(n?.name == Array("Name".utf16) && n?.value == [] && n?.compareHelp == 0 && n?.compareValue == 0)
        var toggleProjection = cell; toggleProjection.value = "0"; toggleProjection.actions = ["AXPress", "AXToggle", "AXSelect"]
        check(ReaderIdentity.selectedIdentityInputs(toggleProjection) == nil)
        named.actions = toggleProjection.actions
        check(ReaderIdentity.selectedIdentityInputs(named)?.compareValue == 0) // named identity still uses title only
        for value in ["", " ", "•••", "A\0B", String(repeating: "a", count: 497), String(repeating: "😀", count: 125)] {
            var item = cell; item.value = value
            check(ReaderIdentity.selectedIdentityInputs(item) == nil)
        }
        var candidate = cell; candidate.value = String(repeating: "a", count: 496)
        check(ReaderIdentity.selectedIdentityInputs(candidate) != nil)
        candidate.value = "😀"; check(ReaderIdentity.selectedIdentityInputs(candidate)?.value == [0xd83d, 0xde00])
        candidate = cell; candidate.subrole = "AXSecureTextField"; check(ReaderIdentity.selectedIdentityInputs(candidate) == nil)
        candidate = cell; candidate.title = "A\0B"; check(ReaderIdentity.selectedIdentityInputs(candidate) == nil)
        candidate = cell; candidate.label = "Unverified label"; check(ReaderIdentity.selectedIdentityInputs(candidate) == nil)
        candidate = cell; candidate.placeholder = "Unverified placeholder"; check(ReaderIdentity.selectedIdentityInputs(candidate) == nil)
        candidate = cell; candidate.frame = nil; check(ReaderIdentity.selectedIdentityInputs(candidate) == nil)
        candidate = cell; candidate.role = .row; candidate.rawRole = "AXRow"; check(ReaderIdentity.selectedIdentityInputs(candidate) == nil)
        candidate.help = "Named by help"; let row = ReaderIdentity.selectedIdentityInputs(candidate)
        check(row?.compareHelp == 1 && row?.compareValue == 0 && row?.value == [])
        func geometry(_ l: Int32, _ t: Int32, _ r: Int32, _ b: Int32, _ role: Int32, _ sub: Int32) -> Bool {
            ReaderIdentity.selectedIdentityGeometryMatches(cell, left: l, top: t, right: r, bottom: b, rawRole: role, subrole: sub)
        }
        check(geometry(10,10,110,35,1,0)); check(!geometry(10,10,110,35,0,0)); check(!geometry(10,10,110,35,1,2))
        check(!geometry(10,10,110,35,99,0)); check(!geometry(10,10,110,35,1,99))
        check(!geometry(200,100,300,125,1,0)); check(!geometry(10,10,0,35,1,0)); check(!geometry(.min,10,.max,35,1,0))

        // The extracted production reader is compiled using the actual C
        // header. All OS/lease state and the native result here are inert fakes.
        fixture_selected_mode(0)
        let success = try await reader.confirmBoundSelectedItem(cell, within: window, expected: expected)
        check(success && fixture_selected_calls() == 1)
        for mode: Int32 in [1,2,4] {
            fixture_selected_mode(mode)
            let result = try await reader.confirmBoundSelectedItem(cell, within: window, expected: expected)
            check(!result && fixture_selected_calls() == 1)
        }
        fixture_selected_mode(3) // revoke while native call is in progress
        do { _ = try await reader.confirmBoundSelectedItem(cell, within: window, expected: expected); preconditionFailure("revoked proof accepted") }
        catch { check(error is CancellationError && fixture_selected_calls() == 1) }
        fixture_selected_mode(5) // revoked before worker admission
        do { _ = try await reader.confirmBoundSelectedItem(cell, within: window, expected: expected); preconditionFailure("revoked proof accepted") }
        catch { check(error is CancellationError && fixture_selected_calls() == 0) }
        fixture_selected_mode(0)
        let invalid = try await reader.confirmBoundSelectedItem(cell, within: window,
            expected: .init(selected: false, handleGeneration: 18, nativeType: 16))
        check(!invalid && fixture_selected_calls() == 0)
        print("\(checks) Swift selected identity / actual C ABI / lease-fence assertions passed (synthetic only).")
        checks = 0
        let field = ScreenElement(id: ElementID(rawValue: "field"), role: .textField, rawRole: "AXTextField",
                                  title: "Field", value: "A", frame: Rect(x: 10, y: 10, width: 100, height: 25), app: app)
        let wholeExpected = BoundWholeValueComparison(matchesExpected: true, handleGeneration: 19, nativeType: 24)
        let fields = ReaderIdentity.wholeValueIdentityInputs(field)
        check(fields?.name == Array("Field".utf16) && fields?.compareHelp == 0 && fields?.help == [])
        var edited = field; edited.title = nil
        check(ReaderIdentity.wholeValueIdentityInputs(edited) == nil) // its value never names the field
        edited.help = "Named by help"; let helped = ReaderIdentity.wholeValueIdentityInputs(edited)
        check(helped?.name == [] && helped?.compareHelp == 1 && helped?.help == Array("Named by help".utf16))
        edited = field; edited.title = "\0"; check(ReaderIdentity.wholeValueIdentityInputs(edited) == nil)
        edited = field; edited.title = String(repeating: "a", count: 16_385); check(ReaderIdentity.wholeValueIdentityInputs(edited) == nil)
        edited = field; edited.subrole = "AXSecureTextField"; check(ReaderIdentity.wholeValueIdentityInputs(edited) == nil)
        edited = field; edited.label = "Unproven label"; check(ReaderIdentity.wholeValueIdentityInputs(edited) == nil)
        edited = field; edited.placeholder = "Unproven placeholder"; check(ReaderIdentity.wholeValueIdentityInputs(edited) == nil)
        edited = field; edited.frame = nil; check(ReaderIdentity.wholeValueIdentityInputs(edited) == nil)
        edited = field; edited.role = .slider; check(ReaderIdentity.wholeValueIdentityInputs(edited) == nil)
        func wholeGeometry(_ l: Int32, _ t: Int32, _ r: Int32, _ b: Int32, _ role: Int32, _ sub: Int32) -> Bool {
            ReaderIdentity.wholeValueIdentityGeometryMatches(field, left: l, top: t, right: r, bottom: b, rawRole: role, subrole: sub)
        }
        check(wholeGeometry(10,10,110,35,0,0)); check(!wholeGeometry(10,10,110,35,1,0)); check(!wholeGeometry(10,10,110,35,0,2))
        check(!wholeGeometry(10,10,110,35,99,0)); check(!wholeGeometry(10,10,110,35,0,1)); check(!wholeGeometry(300,300,400,325,0,0))
        check(!wholeGeometry(.min,10,.max,35,0,0))
        fixture_selected_mode(0)
        let wholeOK = try await reader.confirmBoundWholeValueAlreadySatisfied("A", of: field, within: window, expected: wholeExpected)
        check(wholeOK && fixture_selected_calls() == 1)
        for mode: Int32 in [1,2,4] {
            fixture_selected_mode(mode)
            let result = try await reader.confirmBoundWholeValueAlreadySatisfied("A", of: field, within: window, expected: wholeExpected)
            check(!result && fixture_selected_calls() == 1)
        }
        fixture_selected_mode(3)
        do { _ = try await reader.confirmBoundWholeValueAlreadySatisfied("A", of: field, within: window, expected: wholeExpected); preconditionFailure("revoked proof accepted") }
        catch { check(error is CancellationError && fixture_selected_calls() == 1) }
        fixture_selected_mode(5)
        do { _ = try await reader.confirmBoundWholeValueAlreadySatisfied("A", of: field, within: window, expected: wholeExpected); preconditionFailure("revoked proof accepted") }
        catch { check(error is CancellationError && fixture_selected_calls() == 0) }
        fixture_selected_mode(0)
        let differentValue = try await reader.confirmBoundWholeValueAlreadySatisfied("B", of: field, within: window, expected: wholeExpected)
        check(!differentValue && fixture_selected_calls() == 0)
        let notEqual = try await reader.confirmBoundWholeValueAlreadySatisfied("A", of: field, within: window,
            expected: .init(matchesExpected: false, handleGeneration: 19, nativeType: 24))
        check(!notEqual && fixture_selected_calls() == 0)
        print("\(checks) Swift whole-value identity / actual C ABI / lease-fence assertions passed (synthetic only).")
        checks = 0
        // The post-effect wrapper reuses the exact same C proof but compares the
        // requested changed whole value, never the older approved baseline.
        fixture_selected_mode(0); fixture_selected_expect_whole_unit(66)
        let postOK = try await reader.confirmBoundWholeValueEffect("B", of: field, within: window, expected: wholeExpected)
        check(postOK && fixture_selected_calls() == 1)
        for mode: Int32 in [1,2,4] {
            fixture_selected_mode(mode); fixture_selected_expect_whole_unit(66)
            let result = try await reader.confirmBoundWholeValueEffect("B", of: field, within: window, expected: wholeExpected)
            check(!result && fixture_selected_calls() == 1)
        }
        fixture_selected_mode(3); fixture_selected_expect_whole_unit(66)
        do { _ = try await reader.confirmBoundWholeValueEffect("B", of: field, within: window, expected: wholeExpected); preconditionFailure("revoked proof accepted") }
        catch { check(error is CancellationError && fixture_selected_calls() == 1) }
        fixture_selected_mode(5); fixture_selected_expect_whole_unit(66)
        do { _ = try await reader.confirmBoundWholeValueEffect("B", of: field, within: window, expected: wholeExpected); preconditionFailure("revoked proof accepted") }
        catch { check(error is CancellationError && fixture_selected_calls() == 0) }
        fixture_selected_mode(0)
        let noChange = try await reader.confirmBoundWholeValueEffect("A", of: field, within: window, expected: wholeExpected)
        check(!noChange && fixture_selected_calls() == 0)
        let invalidReceipt = try await reader.confirmBoundWholeValueEffect("B", of: field, within: window,
            expected: .init(matchesExpected: false, handleGeneration: 19, nativeType: 24))
        check(!invalidReceipt && fixture_selected_calls() == 0)
        let unsafeDesired = try await reader.confirmBoundWholeValueEffect("B\0", of: field, within: window, expected: wholeExpected)
        check(!unsafeDesired && fixture_selected_calls() == 0)
        var ambiguous = field; ambiguous.title = nil
        let unjustified = try await reader.confirmBoundWholeValueEffect("B", of: ambiguous, within: window, expected: wholeExpected)
        check(!unjustified && fixture_selected_calls() == 0)
        print("\(checks) Swift post-whole-field receipt / same actual C ABI / lease-fence assertions passed (synthetic only).")
        checks = 0
        let box = ScreenElement(id: ElementID(rawValue: "checkbox"), role: .checkbox, rawRole: "AXCheckBox",
                                title: "Choice", value: "0", frame: Rect(x: 10, y: 10, width: 100, height: 25), app: app)
        let beforeBox = BoundCheckboxState(isOn: false, handleGeneration: 20)
        let boxFields = ReaderIdentity.checkboxIdentityInputs(box)
        check(boxFields?.name == Array("Choice".utf16) && boxFields?.compareHelp == 0 && boxFields?.help == [])
        var switched = box; switched.value = "1"
        check(ReaderIdentity.checkboxIdentityInputs(switched)?.name == boxFields?.name) // binary state never names it
        switched.title = nil; check(ReaderIdentity.checkboxIdentityInputs(switched) == nil)
        switched.help = "Named by help"; let boxHelp = ReaderIdentity.checkboxIdentityInputs(switched)
        check(boxHelp?.name == [] && boxHelp?.compareHelp == 1 && boxHelp?.help == Array("Named by help".utf16))
        switched = box; switched.title = "\0"; check(ReaderIdentity.checkboxIdentityInputs(switched) == nil)
        switched = box; switched.subrole = "AXSecureTextField"; check(ReaderIdentity.checkboxIdentityInputs(switched) == nil)
        switched = box; switched.role = .radio; check(ReaderIdentity.checkboxIdentityInputs(switched) == nil)
        func boxGeometry(_ l: Int32, _ t: Int32, _ r: Int32, _ b: Int32, _ sub: Int32) -> Bool {
            ReaderIdentity.checkboxIdentityGeometryMatches(box, left: l, top: t, right: r, bottom: b, subrole: sub)
        }
        check(boxGeometry(10,10,110,35,0)); check(!boxGeometry(10,10,110,35,2)); check(!boxGeometry(10,10,110,35,99))
        check(!boxGeometry(300,300,400,325,0)); check(!boxGeometry(10,10,0,35,0))
        fixture_selected_mode(0)
        let boxOK = try await reader.confirmBoundCheckboxEffect(box, within: window, before: beforeBox)
        check(boxOK && fixture_selected_calls() == 1)
        fixture_selected_mode(0); fixture_selected_expect_checkbox_before(1)
        let reverse = try await reader.confirmBoundCheckboxEffect(box, within: window, before: .init(isOn: true, handleGeneration: 20))
        check(reverse && fixture_selected_calls() == 1)
        for mode: Int32 in [1,2,4] {
            fixture_selected_mode(mode)
            let result = try await reader.confirmBoundCheckboxEffect(box, within: window, before: beforeBox)
            check(!result && fixture_selected_calls() == 1)
        }
        fixture_selected_mode(3)
        do { _ = try await reader.confirmBoundCheckboxEffect(box, within: window, before: beforeBox); preconditionFailure("revoked proof accepted") }
        catch { check(error is CancellationError && fixture_selected_calls() == 1) }
        fixture_selected_mode(5)
        do { _ = try await reader.confirmBoundCheckboxEffect(box, within: window, before: beforeBox); preconditionFailure("revoked proof accepted") }
        catch { check(error is CancellationError && fixture_selected_calls() == 0) }
        fixture_selected_mode(0)
        let missingBox = try await reader.confirmBoundCheckboxEffect(box, within: window, before: .init(isOn: false, handleGeneration: 0))
        check(!missingBox && fixture_selected_calls() == 0)
        switched = box; switched.title = nil
        let unnamedBox = try await reader.confirmBoundCheckboxEffect(switched, within: window, before: beforeBox)
        check(!unnamedBox && fixture_selected_calls() == 0)
        print("\(checks) Swift post-checkbox receipt / actual C ABI / lease-fence assertions passed (synthetic only).")
    }
}
