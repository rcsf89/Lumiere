import Foundation
import VersaillesCore

/// Strict option grammar shared by the standalone command and the dry-run alias.
/// Reject anything that could request a live session, provider, credentials, capture, or overlay.
public struct TrainingOptions: Equatable, Sendable {
    public var actionsFile: String?
    public var scenario: TrainingScenario?

    public static func parse(_ arguments: [String], legacyDryRun: Bool = false) throws -> TrainingOptions {
        var path: String?
        var scenario: TrainingScenario?
        var sawDryRun = false
        var sawLegacyTask = false
        var i = 0
        while i < arguments.count {
            let item = arguments[i]
            if item == "--actions-file" {
                guard path == nil, i + 1 < arguments.count else { throw TrainingError.invalidOptions }
                let value = arguments[i + 1]
                guard !value.isEmpty, !value.hasPrefix("-") else { throw TrainingError.invalidOptions }
                guard scenario == nil else { throw TrainingError.invalidOptions }
                path = value
                i += 2
            } else if item == "--scenario" {
                guard scenario == nil, path == nil, i + 1 < arguments.count,
                      let selected = TrainingScenario(rawValue: arguments[i + 1]) else {
                    throw TrainingError.invalidOptions
                }
                scenario = selected
                i += 2
            } else if legacyDryRun, item == "--dry-run", !sawDryRun {
                sawDryRun = true
                i += 1
            } else if legacyDryRun, !sawLegacyTask, !item.hasPrefix("-") {
                // A former run task is intentionally not used or echoed by the simulator.
                sawLegacyTask = true
                i += 1
            } else {
                throw TrainingError.invalidOptions
            }
        }
        guard !legacyDryRun || sawDryRun else { throw TrainingError.invalidOptions }
        return TrainingOptions(actionsFile: path, scenario: scenario)
    }
    /// Legacy dry-run files must be ordinary paths on a drive, never UNC/device paths,
    /// alternate data streams, dot segments, named pipes, or NT device aliases.
    /// The CLI separately validates the volume and every existing component.
    public static func localDrivePrefixes(_ path: String) throws -> [String] {
        let normalized = path.replacingOccurrences(of: "/", with: "\\")
        let bytes = Array(normalized.utf8)
        guard bytes.count >= 4, ((65...90).contains(bytes[0]) || (97...122).contains(bytes[0])),
              bytes[1] == 58, bytes[2] == 92 else { throw TrainingError.invalidFile }
        let root = String(decoding: bytes.prefix(3), as: UTF8.self)
        let remainder = String(decoding: bytes.dropFirst(3), as: UTF8.self)
        var prefixes = [root]
        var current = root
        for component in remainder.components(separatedBy: "\\") {
            guard !component.isEmpty, component != ".", component != "..",
                  !component.hasSuffix("."), !component.hasSuffix(" "),
                  !component.contains(where: { $0.isNewline || $0.isASCII && ($0.asciiValue ?? 32) < 32 }),
                  component.rangeOfCharacter(from: CharacterSet(charactersIn: ":<>|?*\"")) == nil else {
                throw TrainingError.invalidFile
            }
            let stem = String(component.split(separator: ".", omittingEmptySubsequences: false).first ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let reserved = ["CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$"]
            let numberedDevices = ["COM", "LPT"].flatMap { prefix in
                ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "¹", "²", "³"].map { prefix + $0 }
            }
            guard !reserved.contains(stem), !numberedDevices.contains(stem) else {
                throw TrainingError.invalidFile
            }
            if !current.hasSuffix("\\") { current += "\\" }
            current += component
            prefixes.append(current)
        }
        guard prefixes.count > 1 else { throw TrainingError.invalidFile }
        return prefixes
    }

}

public enum TrainingError: Error, Equatable, Sendable {
    case invalidOptions
    case inputTooLarge
    case invalidFile
    case invalidFixture
}

/// Only the canonical parser and the static Core safety taxonomy are used here.
/// There is no executor, observation, provider, microphone, system prompt, persistent
/// confirmation preference or simulated change to the actual desktop.
public struct TrainingPreview: Sendable {
    public static let maxBytes = 128 * 1024
    public static let maxLines = 128

    /// A fixed, fictitious exercise. The same harmless placeholder is evaluated in a
    /// neutral mock context and with a protected field to illustrate static safety differences.
    public static let example = """
    open "Notebook"
    type "sample"
    press return
    wait 100
    done
    """

    public let proposed: Int
    public let malformed: Int
    public let hypotheticalAllow: Int
    public let hypotheticalConfirm: Int
    public let hypotheticalBlock: Int
    public let protectedFieldBlocks: Int
    private let kinds: [ActionSummaryKind: Int]

    public static func inspect(_ input: String) throws -> TrainingPreview {
        guard input.utf8.count <= maxBytes else { throw TrainingError.inputTooLarge }
        let lines = input.components(separatedBy: .newlines)
        let active = lines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard active.count <= maxLines else { throw TrainingError.inputTooLarge }
        var counts: [ActionSummaryKind: Int] = [:]
        var proposed = 0, malformed = 0, allow = 0, confirm = 0, block = 0, protectedBlocks = 0
        var terminal = false
        let gate = SafetyGate()
        let date = Date(timeIntervalSince1970: 0)
        for line in active {
            // Never ignore trailing content as an approved action, or treat "done" as an effect.
            guard !terminal else { malformed += 1; continue }
            if line == "done" { terminal = true; continue }
            guard let action = Action(line: line) else { malformed += 1; continue }
            proposed += 1
            counts[ActionSummaryKind(action: action), default: 0] += 1
            let step = ActionStep(id: UUID(), action: action, origin: .planner)
            // These deliberately fictional contexts provide no authorization for a real operation.
            // Raw summaries/reasons are never stored or shown.
            let neutral = SafetyContext(target: TargetContext(), now: date)
            switch gate.evaluate(step: step, context: neutral, taint: .clean).verdict {
            case .allow: allow += 1
            case .confirm: confirm += 1
            case .block: block += 1
            }
            if ActionSummaryKind(action: action) == .text {
                let protected = SafetyContext(target: TargetContext(isSecureTextField: true), now: date)
                if gate.evaluate(step: step, context: protected, taint: .clean).verdict == .block {
                    protectedBlocks += 1
                }
            }
        }
        return TrainingPreview(proposed: proposed, malformed: malformed, hypotheticalAllow: allow,
                               hypotheticalConfirm: confirm, hypotheticalBlock: block,
                               protectedFieldBlocks: protectedBlocks, kinds: counts)
    }

    public func count(_ kind: ActionSummaryKind) -> Int { kinds[kind, default: 0] }

    public var localText: String {
        (["MODO DE TREINO — SIMULAÇÃO. Nada foi executado.",
          "Propostas reconhecidas: \(proposed)", "Linhas inválidas: \(malformed)"]
         + ActionSummaryKind.allCases.map { "\($0.label): \(count($0))" }
         + ["Taxonomia em contexto fictício (não são permissões reais):",
            "Permitiria: \(hypotheticalAllow)", "Pediria confirmação: \(hypotheticalConfirm)",
            "Bloquearia: \(hypotheticalBlock)", "Escrita bloqueada num campo protegido fictício: \(protectedFieldBlocks)",
            "Ações executadas: 0", "Chamadas a modelos ou entrada real: 0",
            "Uma execução real precisa de observação atual, âmbito e avaliação próprios."]).joined(separator: "\n")
    }
}
