import Foundation
import Testing
@testable import LumiereCore

@Suite("Screen instruction raw tag and field boundaries")
struct ScreenInstructionFieldBoundaryTests {
    private static let detected = ScreenInstructionAssessment(probability: 0.8, signals: ["unicode-tags"])
    private static let app = AppRef(bundleID: "test.synthetic", name: "Fixture", pid: 1)
    private static let id = ElementID(rawValue: "field")

    @Test func rawTagRangeAndItsNeighboursHaveExactAssessments() throws {
        // Check every valid tag and two near misses on opposite sides, not just a single encoded word.
        for number in [0xDFFFF] + Array(0xE0000...0xE007F) + [0xE0080, 0xE0100] {
            let scalar = try #require(Unicode.Scalar(number))
            // A preceding four-byte non-tag shares the leading F3 byte; the scanner must continue.
            let text = "\u{E0080}a" + String(scalar) + "\u{0301}"
            let expected: ScreenInstructionAssessment = (0xE0000...0xE007F).contains(number) ? Self.detected : .none
            for scope in [ScreenInstructionDetector.ScanScope.aroundAnchors, .wholeText] {
                #expect(ScreenInstructionDetector.assess(visibleTexts: [text], hiddenTexts: [], scope: scope) == expected)
                #expect(ScreenInstructionDetector.assess(visibleTexts: [], hiddenTexts: [text], scope: scope) == expected)
            }
        }
    }

    @Test func editableFocusExcludesOnlyTheValueAndSecureFieldsExcludeEverySurface() {
        let fields: [WritableKeyPath<ScreenElement, String?>] = [\.title, \.label, \.value, \.placeholder, \.help]
        for (index, field) in fields.enumerated() {
            var element = ScreenElement(id: Self.id, role: .textField, rawRole: "AXTextField")
            element[keyPath: field] = "\u{E0061}"
            func inspect(_ element: ScreenElement, focused: ElementID? = nil) -> ScreenInstructionAssessment {
                let page = AccessibilitySnapshot(app: Self.app, elements: [element], capturedAt: Date(timeIntervalSince1970: 0), focusedElement: focused)
                return ScreenInstructionDetector.assess(snapshot: page)
            }
            #expect(inspect(element) == Self.detected)
            #expect(inspect(element, focused: Self.id) == (index == 2 ? .none : Self.detected))
            element.isFocused = true
            #expect(inspect(element) == (index == 2 ? .none : Self.detected))
            element.isFocused = false
            element.subrole = "AXSecureTextField"
            #expect(inspect(element) == .none)
            element.subrole = nil; element.rawRole = "AXSecureTextField"
            #expect(inspect(element) == .none)
        }
    }
}
