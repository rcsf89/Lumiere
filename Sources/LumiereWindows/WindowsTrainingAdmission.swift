import Foundation
import LumiereCore
import LumiereRuntime

/// A reservation is made synchronously in the native callback, before the real
/// operation is handed to an async Task. Late training replies cannot replace
/// a request that has meanwhile been admitted. Contains no session or model objects.
public final class WindowsTrainingAdmission: @unchecked Sendable {
    public enum RealOperation: Equatable, Sendable {
        case task, voice, stop, settings, confirmation

        fileprivate var activatesSession: Bool { self == .task || self == .voice }
    }
    public struct RealTicket: Equatable, Sendable {
        fileprivate let id: Foundation.UUID
        fileprivate let operation: RealOperation
        fileprivate let voiceAtAdmission: Foundation.UUID?
        fileprivate let stopEpoch: UInt64
        fileprivate let desktopLifetime: Foundation.UUID
    }
    public enum TrainingCheck: Equatable, Sendable {
        case check(Foundation.UUID), busy, alreadyPending, closed, unavailable
    }
    public enum Presentation: Equatable, Sendable { case preview, busy }

    private let lock = NSLock()
    private var active: Set<Foundation.UUID> = []
    // Independent of WTS availability: a Stop invalidates pre-Stop text and
    // voice admissions, not settings, confirmation or the session itself.
    private var stopEpoch: UInt64 = 0
    // Exactly one ordinary typed/voice activation may still cross setup into
    // the actor. A later real gesture cannot leave that older queued callback
    // authorized. This is separate from an already opened voice capture and
    // from Stop; the conservative voice reservation stays until Stop.
    private var latestInputActivation: Foundation.UUID?
    private var pendingStops: Set<Foundation.UUID> = []
    private struct ActivationWaiter {
        let ticket: RealTicket
        let waitID: Foundation.UUID
        let continuation: CheckedContinuation<Bool, Never>
    }
    private var waitingActivations: [Foundation.UUID: ActivationWaiter] = [:]
    private var voiceReservation: Foundation.UUID?
    private var checking: Foundation.UUID?
    private var latencyApplied: Foundation.UUID?
    private var closed = false
    /// WTS session availability, orthogonal to `closed`, active work and the
    /// voice reservation: locking neither closes the shell nor releases a
    /// reservation, and unlocking presents nothing by itself.
    private var sessionAvailable = true
    private var desktopLifetime = Foundation.UUID()

    public init() {}

    public var isSessionAvailable: Bool { lock.withLock { sessionAvailable } }

    /// Mirror the Windows session becoming available/unavailable. Becoming
    /// unavailable kills a pending training check, so it can never present —
    /// including after a later unlock; becoming available only clears the
    /// flag and presents nothing. Active work, the voice reservation and
    /// `closed` are left exactly as they were.
    public func setSessionAvailable(_ available: Bool) {
        let withdrawn = lock.withLock { () -> [ActivationWaiter] in
            if sessionAvailable && !available { desktopLifetime = Foundation.UUID() }
            sessionAvailable = available
            if !available {
                checking = nil
                return takeWaitingActivationsLocked()
            }
            return []
        }
        // Never resume an async continuation while holding the admission lock.
        for waiter in withdrawn { waiter.continuation.resume(returning: false) }
    }

    /// Real work has priority; it supersedes a pending training-state check.
    /// While the Windows session is unavailable only an explicit stop is
    /// admitted; task, voice, settings and confirmation work is refused
    /// synchronously, before any assembly could be created for it.
    public func beginReal(_ operation: RealOperation) -> RealTicket? {
        let (ticket, withdrawn) = lock.withLock { () -> (RealTicket?, [ActivationWaiter]) in
            guard !closed else { return (nil, []) }
            guard sessionAvailable || operation == .stop else { return (nil, []) }
            checking = nil
            let id = Foundation.UUID()
            var withdrawn: [ActivationWaiter] = []
            if operation.activatesSession {
                latestInputActivation = id
                // Earlier input callbacks parked behind Stop must not wake as
                // stale requests after the correction has already entered.
                let superseded = waitingActivations.filter { $0.value.ticket.operation.activatesSession }
                for (id, waiter) in superseded {
                    waitingActivations.removeValue(forKey: id)
                    withdrawn.append(waiter)
                }
            }
            if operation == .stop {
                // Invalidate queued starts synchronously at the native Stop
                // admission; the actual interrupt may run much later.
                stopEpoch &+= 1
                pendingStops.insert(id)
                withdrawn = takeWaitingActivationsLocked()
            }
            let ticket = RealTicket(id: id, operation: operation,
                                    voiceAtAdmission: voiceReservation, stopEpoch: stopEpoch,
                                    desktopLifetime: desktopLifetime)
            active.insert(id)
            if operation == .voice { voiceReservation = id }
            return (ticket, withdrawn)
        }
        for waiter in withdrawn { waiter.continuation.resume(returning: false) }
        return ticket
    }

    /// Entry validation for an already admitted real operation. The caller
    /// independently validates its immutable desktop epoch. Retain one here
    /// as well: a pre-lock ticket not yet parked must remain stale on unlock.
    /// Closing invalidates pending
    /// work; explicit Stop is still handled independently by the shell.
    public func acceptsRealWork(_ ticket: RealTicket) -> Bool {
        lock.withLock {
            isCurrentLocked(ticket) && (!ticket.operation.activatesSession || pendingStops.isEmpty)
        }
    }

    private func isCurrentLocked(_ ticket: RealTicket) -> Bool {
        !closed && sessionAvailable && active.contains(ticket.id)
            && (ticket.operation == .stop || ticket.desktopLifetime == desktopLifetime)
            && (!ticket.operation.activatesSession || ticket.stopEpoch == stopEpoch)
            && (!ticket.operation.activatesSession || latestInputActivation == ticket.id)
    }

    private func takeWaitingActivationsLocked() -> [ActivationWaiter] {
        let withdrawn = Array(waitingActivations.values)
        waitingActivations.removeAll()
        return withdrawn
    }

    /// A new explicit text/voice request from after Stop may wait for earlier
    /// interrupts, but must never run ahead of them or inherit a later Stop.
    /// Settings, confirmation and Stop itself keep their existing paths.
    public func waitForEarlierStops(_ ticket: RealTicket) async -> Bool {
        guard ticket.operation.activatesSession else { return true }
        let waitID = Foundation.UUID()
        let accepted: Bool = await withTaskCancellationHandler {
            await withCheckedContinuation { pending in
                let immediate = lock.withLock { () -> Bool? in
                    guard !Task.isCancelled, isCurrentLocked(ticket) else { return false }
                    if pendingStops.isEmpty { return true }
                    guard waitingActivations[ticket.id] == nil else { return false }
                    waitingActivations[ticket.id] = ActivationWaiter(ticket: ticket, waitID: waitID, continuation: pending)
                    return nil
                }
                if let immediate { pending.resume(returning: immediate) }
            }
        } onCancel: { [self] in
            let withdrawn = lock.withLock { () -> ActivationWaiter? in
                // A duplicate call using the same real ticket must not
                // cancel someone else's still-registered continuation.
                guard waitingActivations[ticket.id]?.waitID == waitID else { return nil }
                return waitingActivations.removeValue(forKey: ticket.id)
            }
            withdrawn?.continuation.resume(returning: false)
        }
        return accepted && !Task.isCancelled
    }

    // Test seam: number of synthetic requests actually parked behind Stop.
    internal var waitingActivationCount: Int { lock.withLock { waitingActivations.count } }

    /// A voice invocation may continue asynchronously after its initiating Task
    /// returns. Admit training again only after an explicit stop has completed
    /// (and the caller independently confirms it is not opening/listening).
    public func finishReal(_ ticket: RealTicket, voiceStopped: Bool = false) {
        let ready = lock.withLock { () -> [(ActivationWaiter, Bool)] in
            guard active.remove(ticket.id) != nil else { return [] }
            var ready: [(ActivationWaiter, Bool)] = []
            if let withdrawn = waitingActivations.removeValue(forKey: ticket.id) {
                ready.append((withdrawn, false))
            }
            if ticket.operation == .stop {
                pendingStops.remove(ticket.id)
                if voiceStopped, voiceReservation == ticket.voiceAtAdmission {
                    voiceReservation = nil
                }
                if pendingStops.isEmpty {
                    for waiter in takeWaitingActivationsLocked() {
                        ready.append((waiter, isCurrentLocked(waiter.ticket)))
                    }
                }
            }
            return ready
        }
        // A later Stop may run before these tasks resume. The shell checks
        // the immutable ticket again, including inside the lazy slot.
        for (waiter, accepted) in ready { waiter.continuation.resume(returning: accepted) }
    }

    public func beginTrainingCheck() -> TrainingCheck { beginTrainingCheck(replacing: false) }

    /// The invocation bar issues a fresh native reply ticket for every input.
    /// A newer local command supersedes a pending diagnostic/preview, just as
    /// a subsequent real request does; it cannot leave the older mutation live.
    public func beginLocalTextCheck() -> TrainingCheck { beginTrainingCheck(replacing: true) }

    private func beginTrainingCheck(replacing: Bool) -> TrainingCheck {
        lock.withLock {
            guard !closed else { return .closed }
            guard sessionAvailable else { return .unavailable }
            guard active.isEmpty, voiceReservation == nil else { return .busy }
            guard replacing || checking == nil else { return .alreadyPending }
            let id = Foundation.UUID()
            checking = id
            latencyApplied = nil
            return .check(id)
        }
    }

    /// A check ID admits a single bounded, in-memory latency operation. This lock only
    /// encloses the numeric update/read on the coordinator that called it; no I/O,
    /// await, UI callback or other session/gate lock may be acquired by the operation.
    private struct LatencyAdmission: SessionLatencyControlAdmission {
        let owner: WindowsTrainingAdmission
        let check: Foundation.UUID
        let nativeControl: @Sendable () -> Bool
        func performIfCurrent(_ operation: () -> SessionLatencyControlResult) -> SessionLatencyControlResult? {
            owner.lock.withLock {
                guard !owner.closed, owner.sessionAvailable, owner.active.isEmpty,
                      owner.voiceReservation == nil, owner.checking == check, owner.latencyApplied != check else { return nil }
                owner.latencyApplied = check
                // The native callback may only check the exact local UI ticket and
                // mutate numeric timing memory. It touches no window or other gate.
                guard nativeControl() else { return nil }
                return operation()
            }
        }
    }

    public func latencyAuthorization(check: Foundation.UUID,
                                     nativeControl: @escaping @Sendable () -> Bool = { true }) -> any SessionLatencyControlAdmission {
        LatencyAdmission(owner: self, check: check, nativeControl: nativeControl)
    }

    /// The presenter must only enqueue a nonblocking, non-reentrant native UI message.
    /// Keeping admission locked through enqueue gives the next real callback priority
    /// over any older asynchronous result; the native side also suppresses stale windows.
    public func finishTrainingCheck(_ id: Foundation.UUID, sessionIdle: Bool, present: (Presentation) -> Void) {
        lock.withLock {
            guard !closed, checking == id else { return }
            checking = nil
            // A check that was pending across a lock fence is dead: neither
            // a preview nor the busy text is presented, then or on unlock.
            guard sessionAvailable else { return }
            present(sessionIdle && active.isEmpty && voiceReservation == nil ? .preview : .busy)
        }
    }

    /// Owner is exiting; later callbacks and outstanding checks cannot start training.
    public func close() {
        let withdrawn = lock.withLock { () -> [ActivationWaiter] in
            closed = true
            checking = nil
            return takeWaitingActivationsLocked()
        }
        for waiter in withdrawn { waiter.continuation.resume(returning: false) }
    }
}

/// Fixed GUI output only. No caller-supplied payload, path or session is accepted;
/// this type has no reference to the real coordinator, its dependencies or its history.
public enum WindowsTrainingPresentation {
    public static var busy: String { InterfaceText.localized("Treino indisponível: termina o pedido atual ou escolhe Parar agente para fechar a escuta. A sessão ficou como estava.") }
    public static var failed: String { failureText(language: .current()) }

    private static func failureText(language: InterfaceLanguage) -> String {
        InterfaceText.localized("MODO DE TREINO — SIMULAÇÃO. Não foi possível preparar o exercício. Nada foi executado.", language: language)
    }

    /// Native transport accepts only the canonical decimal request identifier.
    public static func requestID(_ payload: String) -> UInt64? {
        guard payload.utf8.count <= 20, let id = UInt64(payload), id > 0,
              String(id) == payload else { return nil }
        return id
    }

    public struct Request: Equatable, Sendable {
        public let id: UInt64
        public let scenario: TrainingScenario
    }

    /// The callback carries exactly the correlation id and an allowlisted scenario.
    /// No arbitrary instructions, action lines, file paths or text can cross it.
    public static func request(_ payload: String) -> Request? {
        guard payload.utf8.count <= 32 else { return nil }
        let parts = payload.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let id = requestID(String(parts[0])),
              let scenario = TrainingScenario(rawValue: String(parts[1])) else { return nil }
        return Request(id: id, scenario: scenario)
    }

    public static func exampleText(scenario: TrainingScenario = .text, language: InterfaceLanguage = .current()) -> String {
        do { return try TrainingPlanPreview.make(scenario).localizedText(language: language) }
        catch { return failureText(language: language) }
    }
}

/// Holds the real resource lazily. Reading its current state for training must
/// not invoke the factory, which is reserved for explicit real operations.
public actor WindowsLazySessionSlot<Resource: Sendable> {
    private let factory: @Sendable () -> Resource
    private var resource: Resource?
    private var closed = false

    public init(factory: @escaping @Sendable () -> Resource) {
        self.factory = factory
    }

    public func existing() -> Resource? { resource }

    public func obtainForRealWork(admission: WindowsExplicitActivationTicket? = nil) -> Resource? {
        // Check again inside the actor: the caller may have been suspended
        // waiting to enter it. This is not permission to run a slow factory
        // under the shell/mirror lock; its caller checks again on return.
        guard !closed, (admission?.isCurrent ?? true) else { return nil }
        if let resource { return resource }
        let created = factory()
        resource = created
        return created
    }

    public func close() -> Resource? {
        closed = true
        let retired = resource
        resource = nil
        return retired
    }
}
