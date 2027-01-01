import Foundation
import Testing
import LumiereCore

@Suite("TransactionalUndo")
struct TransactionalUndoTests {
    private func record(_ label: String, _ reversibility: Reversibility,
                        applied: Bool = true, undone: Bool = false) -> TransactionRecord {
        TransactionRecord(journalEntryID: UUID(), redactedLabel: label,
                          reversibility: reversibility, effectApplied: applied, undone: undone)
    }

    @Test("Undo plan is LIFO and stops at the irreversible barrier")
    func planStopsAtBarrier() {
        let plan = UndoPlan.plan(from: [
            record("type (3 chars)", .reversible),
            record("send message", .irreversibleExternal),
            record("set-value @e1 (5 chars)", .reversible),
            record("type (2 chars)", .reversible),
        ])
        #expect(plan.steps.map(\.redactedLabel) == ["type (2 chars)", "set-value @e1 (5 chars)"])
        #expect(plan.barrier?.redactedLabel == "send message")
        #expect(!plan.isComplete)
        #expect(plan.spokenSummaryPT.contains("Paro antes de"))
    }

    @Test("Unapplied and already-undone actions are skipped, not barriers")
    func planSkipsInert() {
        let plan = UndoPlan.plan(from: [
            record("click @e2", .irreversibleLocal, applied: false),
            record("type (1 chars)", .reversible, undone: true),
            record("type (4 chars)", .reversible),
        ])
        #expect(plan.steps.count == 1)
        #expect(plan.isComplete)
    }

    @Test("Empty plan explains itself in PT-PT")
    func emptyPlanWording() {
        #expect(UndoPlan.plan(from: []).spokenSummaryPT == "Não há nada para desfazer.")
        let blocked = UndoPlan.plan(from: [record("delete file", .irreversibleExternal)])
        #expect(blocked.steps.isEmpty)
        #expect(blocked.spokenSummaryPT.hasPrefix("Não consigo desfazer"))
    }

    @Test("Classification from journal entry follows undo strategy and risk")
    func classification() {
        let reversible = JournalEntry(outcome: .success, duration: .zero,
                                     undoStrategy: .pressUndoShortcut(try! KeyCombo(key: "z", modifiers: [.command])))
        #expect(TransactionRecord(entry: reversible).reversibility == .reversible)
        let external = JournalEntry(risk: .high, outcome: .success, duration: .zero,
                                    undoStrategy: .none(reason: "send"))
        #expect(TransactionRecord(entry: external).reversibility == .irreversibleExternal)
        let local = JournalEntry(risk: .low, outcome: .success, duration: .zero,
                                 undoStrategy: .none(reason: "click"))
        #expect(TransactionRecord(entry: local).reversibility == .irreversibleLocal)
    }

    @Test("Outbox cannot dispatch without confirmation")
    func outboxRequiresConfirmation() throws {
        let item = OutboxItem(idempotencyKey: "send-1", redactedLabel: "enviar mensagem")
        #expect(throws: OutboxItem.TransitionError.self) { try item.transition(to: .dispatched) }
        #expect(throws: OutboxItem.TransitionError.self) { try item.transition(to: .confirmed) }
        let awaiting = try item.transition(to: .awaitingConfirmation)
        #expect(throws: OutboxItem.TransitionError.self) { try awaiting.transition(to: .dispatched) }
        let confirmed = try awaiting.transition(to: .confirmed)
        let dispatched = try confirmed.transition(to: .dispatched)
        #expect(dispatched.state == .dispatched)
        #expect(throws: OutboxItem.TransitionError.self) { try dispatched.transition(to: .cancelled) }
        #expect(item.confirmationPromptPT.contains("não pode ser desfeito"))
    }

    @Test("Outbox expires instead of dispatching stale, cancel always allowed pre-dispatch")
    func outboxExpiryAndCancel() throws {
        let start = Date(timeIntervalSince1970: 1_000)
        let item = OutboxItem(idempotencyKey: "pay-1", redactedLabel: "pagar",
                              createdAt: start, confirmationWindow: 60)
        let awaiting = try item.transition(to: .awaitingConfirmation, now: start)
        #expect(throws: OutboxItem.TransitionError.expired) {
            try awaiting.transition(to: .confirmed, now: start.addingTimeInterval(61))
        }
        let expired = try awaiting.transition(to: .expired, now: start.addingTimeInterval(61))
        #expect(expired.state == .expired)
        #expect(try item.transition(to: .cancelled, now: start).state == .cancelled)
    }

    @Test("Outbox enqueue is idempotent per key while pending")
    func outboxIdempotency() {
        var outbox = Outbox(maxItems: 2)
        let first = outbox.enqueue(OutboxItem(idempotencyKey: "k", redactedLabel: "a"))
        let again = outbox.enqueue(OutboxItem(idempotencyKey: "k", redactedLabel: "a"))
        #expect(first?.id == again?.id)
        #expect(outbox.items.count == 1)
        #expect(outbox.pending.count == 1)
    }

    @Test("Resubmitting a dispatched key returns the dispatched item, never a duplicate")
    func outboxIdempotencyAfterDispatch() throws {
        var outbox = Outbox(maxItems: 10)
        let enqueued99 = outbox.enqueue(OutboxItem(idempotencyKey: "send-9", redactedLabel: "enviar"))
        let item = try #require(enqueued99)
        let awaiting = try item.transition(to: .awaitingConfirmation)
        let applied101 = outbox.apply(awaiting)
        #expect(applied101)
        let confirmed = try awaiting.transition(to: .confirmed)
        let applied103 = outbox.apply(confirmed)
        #expect(applied103)
        let dispatched = try confirmed.transition(to: .dispatched)
        let applied105 = outbox.apply(dispatched)
        #expect(applied105)
        let resubmitted = outbox.enqueue(OutboxItem(idempotencyKey: "send-9", redactedLabel: "enviar"))
        #expect(resubmitted?.id == item.id)
        #expect(resubmitted?.state == .dispatched)
        #expect(outbox.items.count == 1)
        #expect(outbox.pending.isEmpty)
    }

    @Test("Apply validates transitions; illegal update changes nothing")
    func outboxApplyValidates() {
        var outbox = Outbox()
        let item = outbox.enqueue(OutboxItem(idempotencyKey: "k2", redactedLabel: "x"))!
        var forged = item; forged.state = .dispatched
        let applied118 = outbox.apply(forged)
        #expect(!applied118)
        #expect(outbox.items[0].state == .draft)
        var unknown = OutboxItem(idempotencyKey: "nope", redactedLabel: "y"); unknown.state = .cancelled
        let applied121 = outbox.apply(unknown)
        #expect(!applied121)
    }

    @Test("Full of pending items refuses enqueue instead of evicting confirmed")
    func outboxRefusesWhenPendingFull() throws {
        var outbox = Outbox(maxItems: 1)
        let enqueued127 = outbox.enqueue(OutboxItem(idempotencyKey: "a", redactedLabel: "a"))
        let item = try #require(enqueued127)
        // apply is step-by-step: each intermediate state must be applied.
        let awaiting = try item.transition(to: .awaitingConfirmation)
        let appliedAwaiting = outbox.apply(awaiting)
        #expect(appliedAwaiting)
        let confirmed = try awaiting.transition(to: .confirmed)
        let applied129 = outbox.apply(confirmed)
        #expect(applied129)
        let enq130 = outbox.enqueue(OutboxItem(idempotencyKey: "b", redactedLabel: "b"))
        #expect(enq130 == nil)
        #expect(outbox.items.map(\.idempotencyKey) == ["a"])
        // Terminal items are evictable.
        let dispatched = try confirmed.transition(to: .dispatched)
        let applied134 = outbox.apply(dispatched)
        #expect(applied134)
        let enq135 = outbox.enqueue(OutboxItem(idempotencyKey: "b", redactedLabel: "b"))
        #expect(enq135 != nil)
        #expect(outbox.items.map(\.idempotencyKey) == ["b"])
    }

    @Test("Undo plan limit clamps at zero and still reports the barrier")
    func planLimitZeroReportsBarrier() {
        let records = [record("send", .irreversibleExternal), record("type", .reversible)]
        let zero = UndoPlan.plan(from: records, limit: 0)
        #expect(zero.steps.isEmpty)
        #expect(zero.barrier?.redactedLabel == "send")
        #expect(!zero.isComplete)
        let negative = UndoPlan.plan(from: records, limit: -3)
        #expect(negative.steps.isEmpty)
        #expect(!negative.isComplete)
    }
}
