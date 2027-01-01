import Foundation

/// Transactional undo/outbox model (pure, no I/O, no payloads).
///
/// The journal records what happened; this layer decides, before and after the
/// fact, what can be taken back and what must never leave without an explicit
/// confirmation. Reversible actions get an undo plan (strict LIFO, stopping at
/// the first irreversible barrier). Irreversible effects (sending, deleting,
/// paying, publishing) go through an outbox: they exist first as a draft the
/// user can inspect and cancel, and only dispatch after confirmation.
/// Nothing here stores user text: labels are redacted lines only.

/// How an action's effect can be taken back.
public enum Reversibility: Hashable, Codable, Sendable {
    /// A recorded inverse exists (restore previous value, undo shortcut).
    case reversible
    /// No inverse, but the effect is local and low-stakes (a click, scrolling).
    case irreversibleLocal
    /// Leaves the machine or destroys data; requires outbox confirmation.
    case irreversibleExternal

    public var requiresConfirmation: Bool { self == .irreversibleExternal }
    public var isUndoable: Bool { self == .reversible }
}

/// One action as a transaction: what it was, whether it applied, and how (or
/// whether) it can be undone. Derived from a `JournalEntry`; carries no text.
public struct TransactionRecord: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var journalEntryID: UUID
    public var redactedLabel: String
    public var reversibility: Reversibility
    public var effectApplied: Bool
    public var undone: Bool
    public var recordedAt: Date

    public init(id: UUID = UUID(), journalEntryID: UUID, redactedLabel: String,
                reversibility: Reversibility, effectApplied: Bool,
                undone: Bool = false, recordedAt: Date = Date()) {
        self.id = id
        self.journalEntryID = journalEntryID
        self.redactedLabel = redactedLabel
        self.reversibility = reversibility
        self.effectApplied = effectApplied
        self.undone = undone
        self.recordedAt = recordedAt
    }

    /// Classify from the journal's own undo strategy: a recorded inverse means
    /// reversible; `none` with an external risk level means outbox territory.
    public init(entry: JournalEntry) {
        let reversibility: Reversibility
        if entry.undoStrategy.isUndoable {
            reversibility = .reversible
        } else if let risk = entry.risk, risk >= .high {
            reversibility = .irreversibleExternal
        } else {
            reversibility = .irreversibleLocal
        }
        self.init(journalEntryID: entry.id,
                  redactedLabel: entry.redactedSummary,
                  reversibility: reversibility,
                  effectApplied: entry.effectApplied,
                  undone: entry.undone,
                  recordedAt: entry.recordedAt)
    }

    public var canUndo: Bool { reversibility.isUndoable && effectApplied && !undone }
}

/// A plan to undo the most recent applied actions, newest first. The plan
/// stops at the first applied action that cannot be undone: undoing past it
/// would pretend the barrier never happened.
public struct UndoPlan: Hashable, Sendable {
    public var steps: [TransactionRecord]
    /// The applied action that blocked further undo, if any.
    public var barrier: TransactionRecord?

    public var isEmpty: Bool { steps.isEmpty }
    public var isComplete: Bool { barrier == nil }

    public static func plan(from records: [TransactionRecord], limit: Int = .max) -> UndoPlan {
        let limit = max(0, limit)
        var steps: [TransactionRecord] = []
        var barrier: TransactionRecord?
        for record in records.reversed() {
            guard record.effectApplied, !record.undone else { continue }
            if !record.canUndo {
                // Barrier is reported even at limit 0 / when the step budget
                // is already spent: isComplete must never hide it.
                barrier = record
                break
            }
            // Budget spent: keep scanning (without adding steps) so a
            // barrier behind reversible records is still reported.
            if steps.count < limit { steps.append(record) }
        }
        return UndoPlan(steps: steps, barrier: barrier)
    }

    /// PT-PT explanation the user hears before anything is undone.
    public var spokenSummaryPT: String {
        if steps.isEmpty {
            if let barrier {
                return "Não consigo desfazer: a última ação (\(barrier.redactedLabel)) não pode ser revertida."
            }
            return "Não há nada para desfazer."
        }
        var text = steps.count == 1
            ? "Posso desfazer a última ação: \(steps[0].redactedLabel)."
            : "Posso desfazer \(steps.count) ações, da mais recente para a mais antiga."
        if let barrier {
            text += " Paro antes de \(barrier.redactedLabel), que não pode ser revertida."
        }
        return text
    }
}

/// An irreversible effect waiting in the outbox. State machine:
/// draft → awaitingConfirmation → confirmed → dispatched, with cancelled and
/// expired reachable from any pre-dispatch state. Dispatch from any state
/// other than confirmed is impossible by construction of `transition`.
public struct OutboxItem: Identifiable, Hashable, Codable, Sendable {
    public enum State: String, Hashable, Codable, Sendable {
        case draft, awaitingConfirmation, confirmed, dispatched, cancelled, expired
        public var isTerminal: Bool { self == .dispatched || self == .cancelled || self == .expired }
    }

    public var id: UUID
    /// Caller-supplied idempotency key: re-submitting the same effect reuses
    /// the item instead of dispatching twice.
    public var idempotencyKey: String
    public var redactedLabel: String
    public var state: State
    public var createdAt: Date
    /// Confirmation window; after this the item expires instead of dispatching stale.
    public var expiresAt: Date

    public init(id: UUID = UUID(), idempotencyKey: String, redactedLabel: String,
                createdAt: Date = Date(), confirmationWindow: TimeInterval = 300) {
        self.id = id
        self.idempotencyKey = idempotencyKey
        self.redactedLabel = redactedLabel
        self.state = .draft
        self.createdAt = createdAt
        self.expiresAt = createdAt.addingTimeInterval(max(0, confirmationWindow))
    }

    public enum TransitionError: Error, Equatable, Sendable {
        case illegal(from: State, to: State)
        case expired
    }

    /// The only way to change state. Returns the updated item or throws;
    /// never mutates in place, so a failed transition changes nothing.
    public func transition(to next: State, now: Date = Date()) throws -> OutboxItem {
        if !state.isTerminal, next != .expired, now > expiresAt {
            throw TransitionError.expired
        }
        let legal: Bool
        switch (state, next) {
        case (.draft, .awaitingConfirmation), (.draft, .cancelled), (.draft, .expired),
             (.awaitingConfirmation, .confirmed), (.awaitingConfirmation, .cancelled),
             (.awaitingConfirmation, .expired),
             (.confirmed, .dispatched), (.confirmed, .cancelled), (.confirmed, .expired):
            legal = true
        default:
            legal = false
        }
        guard legal else { throw TransitionError.illegal(from: state, to: next) }
        var copy = self
        copy.state = next
        return copy
    }

    /// PT-PT confirmation prompt; states plainly that it cannot be undone.
    public var confirmationPromptPT: String {
        "Isto não pode ser desfeito: \(redactedLabel). Confirmas que queres avançar?"
    }
}

/// In-memory outbox with idempotency: enqueueing the same key twice returns
/// the existing item. Bounded; terminal items are evicted first.
public struct Outbox: Sendable {
    public private(set) var items: [OutboxItem] = []
    public let maxItems: Int

    public init(maxItems: Int = 100) { self.maxItems = max(1, maxItems) }

    /// Enqueue, or return the existing item for the same idempotency key.
    /// Idempotency covers terminal dispatched items too: resubmitting a key
    /// that already dispatched returns that item, never a fresh dispatchable
    /// duplicate. (Cancelled/expired keys may be resubmitted as new drafts.)
    /// Returns nil when the outbox is full of pending items: only terminal
    /// items are ever evicted, so a confirmed item awaiting dispatch can
    /// never be silently dropped to make room.
    @discardableResult
    public mutating func enqueue(_ item: OutboxItem) -> OutboxItem? {
        if let existing = items.first(where: {
            $0.idempotencyKey == item.idempotencyKey
                && (!$0.state.isTerminal || $0.state == .dispatched)
        }) {
            return existing
        }
        while items.count >= maxItems {
            guard let index = items.firstIndex(where: { $0.state.isTerminal }) else {
                return nil
            }
            items.remove(at: index)
        }
        items.append(item)
        return item
    }

    /// Store a transitioned item, validating the transition from the stored
    /// state. An illegal or unknown update changes nothing and returns false.
    ///
    /// Step-by-step contract: `apply` validates a *single* transition
    /// against the stored state, so callers must apply each intermediate
    /// state in order (draft → awaitingConfirmation → confirmed →
    /// dispatched). Applying a later state directly — e.g. `confirmed`
    /// while the stored item is still `draft` — is illegal and returns
    /// false, even if the caller walked the transitions locally.
    @discardableResult
    public mutating func apply(_ updated: OutboxItem, now: Date = Date()) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == updated.id }) else { return false }
        let current = items[index]
        if current.state == updated.state {
            items[index] = updated
            return true
        }
        guard let validated = try? current.transition(to: updated.state, now: now),
              validated.state == updated.state else { return false }
        items[index] = updated
        return true
    }

    public var pending: [OutboxItem] { items.filter { !$0.state.isTerminal } }
}
