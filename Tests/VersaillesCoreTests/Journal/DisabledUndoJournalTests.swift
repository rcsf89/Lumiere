import Foundation
import Testing
@testable import VersaillesCore

@Suite("Journal without a verified rollback provider")
struct DisabledUndoJournalTests {
    @Test("Successful value changes retain no restoration payload or executable undo entry")
    func noValueRestore() async {
        let withPrevious = ActionJournal(retainsUndo: false)
        let withoutPrevious = ActionJournal(retainsUndo: false)
        let action = ActionStep(id: UUID(), action: .setValue(ElementID(rawValue: "id"), value: "new"), origin: .planner)
        let entry = await withPrevious.record(step: action, outcome: .success, duration: .zero,
                                               previousValue: String(repeating: "private-old-value", count: 30))
        _ = await withoutPrevious.record(step: action, outcome: .success, duration: .zero)
        #expect(entry.effectApplied)
        #expect(!entry.isUndoable)
        #expect(await withPrevious.lastUndoable() == nil)
        #expect(await withPrevious.undoAction(for: entry.id) == nil)
        #expect(await withPrevious.popUndo() == nil)
        #expect(await withPrevious.markUndone(entry.id) == false)
        let storedBytes = await withPrevious.retainedBytes()
        #expect(storedBytes == (await withoutPrevious.retainedBytes()))
    }

    @Test("Text input cannot advertise a keyboard Undo or mark a partial action as reverted")
    func noBlindUndoShortcut() async {
        let journal = ActionJournal(retainsUndo: false)
        let step = ActionStep(id: UUID(), action: .typeText(text: "sample", into: .focused), origin: .planner)
        let entry = await journal.record(step: step, outcome: .failed(reason: "partial"), duration: .zero, effectApplied: true)
        #expect(!entry.isUndoable)
        #expect(await journal.markUndone(entry.id) == false)
        #expect(await journal.popUndo() == nil)
    }
}
