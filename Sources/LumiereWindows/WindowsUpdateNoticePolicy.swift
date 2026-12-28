import Foundation
import LumiereCore

/// Local-only presentation policy used by WindowsUpdateEngine. A validated
/// manifest is not a verified installer. This type has no I/O, timer or install action.
struct WindowsUpdateNoticePolicy<Candidate: Equatable & Sendable>: Sendable {
    enum Phase: Sendable { case available, reviewing, recovery, finished }
    enum Copy: Equatable, Sendable {
        case available, recovery
        var title: String {
            switch self {
            case .available: return InterfaceText.localized("Está disponível uma atualização.")
            case .recovery: return InterfaceText.localized("Não foi possível concluir a transferência.")
            }
        }
        var review: String {
            switch self {
            case .available: return InterfaceText.localized("Ver detalhes")
            case .recovery: return InterfaceText.localized("Rever opções")
            }
        }
        var later: String { InterfaceText.localized("Mais tarde") }
    }
    struct Activity: Equatable, Sendable {
        var dictating: Bool
        var acting: Bool
        var confirming: Bool
        var isIdle: Bool { !dictating && !acting && !confirming }
    }
    /// Opaque, local ticket for matching an outcome; never an engine approval.
    struct Review: Equatable, Sendable {
        fileprivate let candidate: Candidate
        fileprivate let issuer: Foundation.UUID
        fileprivate let serial: UInt64
    }

    private var candidate: Candidate?
    private var phase: Phase = .available
    private var deferred: Candidate?
    private let issuer = Foundation.UUID()
    private var serial: UInt64 = 0
    // Unknown activity must not be interpreted as idle.
    var activity: Activity?

    var visibleNotice: Copy? {
        guard activity?.isIdle == true, candidate != nil, deferred != candidate else { return nil }
        switch phase {
        case .available: return .available
        case .recovery: return .recovery
        case .reviewing, .finished: return nil
        }
    }

    /// The caller must pass the complete accepted identity (not a version label or URL).
    /// A duplicate refresh must not re-open a deferred notice or clear a failure.
    mutating func evaluated(_ newCandidate: Candidate?) {
        guard newCandidate != candidate else { return }
        candidate = newCandidate
        phase = .available
    }

    mutating func later(for id: Candidate) {
        guard id == candidate, visibleNotice != nil else { return }
        deferred = id
    }

    mutating func interruptOpenDetails() {
        guard case .reviewing = phase else { return }
        deferred = candidate
        phase = .available
    }

    func isCurrent(_ review: Review) -> Bool {
        guard case .reviewing = phase else { return false }
        return review.issuer == issuer && review.candidate == candidate && review.serial == serial
    }

    /// An explicit visit to the update section, never an idle/timer callback.
    mutating func revisitFromSettings(for id: Candidate) {
        guard id == candidate, activity?.isIdle == true else { return }
        if deferred == id { deferred = nil }
    }

    /// Opens details only; no download approval, retry, transfer or installation.
    mutating func reviewDetails(for id: Candidate) -> Review? {
        guard id == candidate, visibleNotice != nil, serial < UInt64.max else { return nil }
        serial += 1
        phase = .reviewing
        return Review(candidate: id, issuer: issuer, serial: serial)
    }

    enum Outcome: Sendable { case closed, transferFailed, handled }

    /// Accept only the current details session; discard stale or duplicate callbacks.
    @discardableResult
    mutating func finish(_ review: Review, outcome: Outcome) -> Bool {
        guard isCurrent(review) else { return false }
        switch outcome {
        case .closed:
            deferred = review.candidate
            phase = .available
        case .transferFailed: phase = .recovery
        case .handled: phase = .finished
        }
        return true
    }
}
