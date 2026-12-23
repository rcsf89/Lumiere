import Foundation
import VersaillesRuntime

/// A reservation is made synchronously in the native callback, before the real
/// operation is handed to an async Task. Late training replies cannot replace
/// a request that has meanwhile been admitted. Contains no session or model objects.
public final class WindowsTrainingAdmission: @unchecked Sendable {
    public enum RealOperation: Equatable, Sendable { case task, voice, stop, settings, confirmation }
    public struct RealTicket: Equatable, Sendable {
        fileprivate let id: Foundation.UUID
        fileprivate let operation: RealOperation
        fileprivate let voiceAtAdmission: Foundation.UUID?
    }
    public enum TrainingCheck: Equatable, Sendable {
        case check(Foundation.UUID), busy, alreadyPending, closed
    }
    public enum Presentation: Equatable, Sendable { case preview, busy }

    private let lock = NSLock()
    private var active: Set<Foundation.UUID> = []
    private var voiceReservation: Foundation.UUID?
    private var checking: Foundation.UUID?
    private var closed = false

    public init() {}

    /// Real work has priority; it supersedes a pending training-state check.
    public func beginReal(_ operation: RealOperation) -> RealTicket? {
        lock.withLock {
            guard !closed else { return nil }
            checking = nil
            let id = Foundation.UUID()
            let ticket = RealTicket(id: id, operation: operation, voiceAtAdmission: voiceReservation)
            active.insert(id)
            if operation == .voice { voiceReservation = id }
            return ticket
        }
    }

    /// A voice invocation may continue asynchronously after its initiating Task
    /// returns. Admit training again only after an explicit stop has completed
    /// (and the caller independently confirms it is not opening/listening).
    public func finishReal(_ ticket: RealTicket, voiceStopped: Bool = false) {
        lock.withLock {
            guard active.remove(ticket.id) != nil else { return }
            if ticket.operation == .stop, voiceStopped, voiceReservation == ticket.voiceAtAdmission {
                voiceReservation = nil
            }
        }
    }

    public func beginTrainingCheck() -> TrainingCheck {
        lock.withLock {
            guard !closed else { return .closed }
            guard active.isEmpty, voiceReservation == nil else { return .busy }
            guard checking == nil else { return .alreadyPending }
            let id = Foundation.UUID()
            checking = id
            return .check(id)
        }
    }

    /// The presenter must only enqueue a nonblocking, non-reentrant native UI message.
    /// Keeping admission locked through enqueue gives the next real callback priority
    /// over any older asynchronous result; the native side also suppresses stale windows.
    public func finishTrainingCheck(_ id: Foundation.UUID, sessionIdle: Bool, present: (Presentation) -> Void) {
        lock.withLock {
            guard !closed, checking == id else { return }
            checking = nil
            present(sessionIdle && active.isEmpty && voiceReservation == nil ? .preview : .busy)
        }
    }

    /// Owner is exiting; later callbacks and outstanding checks cannot start training.
    public func close() {
        lock.withLock {
            closed = true
            checking = nil
        }
    }
}

/// Fixed GUI output only. No caller-supplied payload, path or session is accepted;
/// this type has no reference to the real coordinator, its dependencies or its history.
public enum WindowsTrainingPresentation {
    public static let busy = "Treino indisponível: termina o pedido atual ou escolhe Parar agente para fechar a escuta. A sessão ficou como estava."
    public static let failed = "MODO DE TREINO — SIMULAÇÃO. Não foi possível preparar o exercício. Nada foi executado."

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

    public static func exampleText(scenario: TrainingScenario = .text) -> String {
        do { return try TrainingPlanPreview.make(scenario).localText }
        catch { return failed }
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

    public func obtainForRealWork() -> Resource? {
        guard !closed else { return nil }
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
