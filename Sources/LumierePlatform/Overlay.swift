import Foundation
import LumiereCore

/// A portable visual style for highlighting a rectangle.
public enum HighlightStyle: String, CaseIterable, Hashable, Codable, Sendable {
    case outline
    case fill
    case pulse
}

/// A closed, in-memory presentation channel. Neither model prose, a request body nor
/// an action/step count is accepted. An applied effect is not proof of an entire goal.
public enum ObjectiveProgressEvent: Int32, Sendable {
    case began = 1, appliedLocally, blocked, invalidated, finished, completedLocally, incomplete, continuousScroll
}

/// Optional: platforms without a progress surface need not observe these events.
public protocol ObjectiveProgressDisplaying: Sendable {
    func objectiveProgress(_ event: ObjectiveProgressEvent, turnID: UUID, admission: UInt64)
}

/// The floating, user-visible overlay controlled by the agent.
public protocol Overlay: Sendable {
    /// Shows the agent state and optional detail text.
    func show(state: AgentState, detail: String?) async
    /// The turn has terminated successfully after an action actually took effect. This is
    /// presentation only, not a new engine state or evidence that a remote side effect occurred.
    func showCompletedTurn() async
    /// Dismiss only this confirmation after expiry; an old timer must never close a newer card.
    func dismissConfirmation(id: UUID) async
    /// Highlights a rectangle in global screen coordinates.
    func highlight(_ rect: Rect, style: HighlightStyle) async
    /// Shows where the agent intends to move or click.
    func showPointerIntent(at point: Point) async
    /// Requests user confirmation and returns false when it expires or is denied.
    func requestConfirmation(_ request: ConfirmationRequest) async -> Bool
    /// Adds one line to the question on the screen, if there is one: how to answer it. The question stays as it is.
    func showConfirmationHint(_ text: String) async
    /// Says under the question `question`, from its start, that it can be answered by voice; nil takes that back. Kept for
    /// it when it is not on the screen yet. The question does not change to make room: with none, nothing is said.
    func inviteSpokenAnswer(_ text: String?, to question: UUID) async
    /// Writes the answer to a question while it is being written: `text` is all of it so far. With `isComplete` nothing
    /// else comes, and it stays for as long as it takes to read. Plain text: nothing in it is a link or a command.
    func showAnswer(_ text: String, isComplete: Bool) async
    /// Hides all overlay UI.
    func hide() async
}

extension Overlay {
    public func showCompletedTurn() async { await show(state: .idle, detail: nil) }
    public func dismissConfirmation(id: UUID) async { await hide() }
    public func showConfirmationHint(_ text: String) async {}
    public func inviteSpokenAnswer(_ text: String?, to question: UUID) async {}

    /// An overlay with no place for an answer shows it whole, as words that explain themselves.
    public func showAnswer(_ text: String, isComplete: Bool) async {
        if isComplete { await show(state: .interrupted, detail: text) }
    }
}
