import Foundation

/// Where a piece of text came from. Provenance decides two things before
/// egress or action: whether the text may carry instructions, and whether
/// it must be privacy-redacted before leaving the machine.
///
/// Screen/tool text is data, never authority: instructions found there are
/// quoted evidence for the user/system to judge, not commands to follow.
/// Unknown provenance is treated as screen text (fail closed).
public enum ContentProvenance: String, Sendable, Hashable, Codable, CaseIterable {
    case system
    /// Direct user input only: typed or spoken by the user in this session.
    /// Pasted, imported, attached or quoted text is NEVER `.user`, even when
    /// the user supplied the container — its origin is whoever wrote it, so
    /// tag it `.screen`/`.toolOutput`/`.unknown` and let it be redacted and
    /// treated as data. Promoting pasted text to `.user` would let a third
    /// party instruct the agent through the user's clipboard.
    case user
    case screen
    case toolOutput
    case unknown

    /// Only system and user text may instruct the agent.
    public var mayInstruct: Bool { self == .system || self == .user }

    /// Screen, tool and unknown text must pass the privacy redactor
    /// before any provider egress. User text is redacted by the caller's
    /// policy for the destination; system text is ours and already safe.
    public var requiresRedactionBeforeEgress: Bool {
        switch self {
        case .screen, .toolOutput, .unknown: return true
        case .system, .user: return false
        }
    }
}

/// Text carrying its provenance through the pipeline, so a later stage
/// cannot silently promote screen text into an instruction.
public struct ProvenanceTaggedText: Sendable, Hashable, Codable {
    public var text: String
    public var provenance: ContentProvenance

    public init(text: String, provenance: ContentProvenance) {
        self.text = text
        self.provenance = provenance
    }

    /// The text prepared for provider egress: redacted when provenance
    /// demands it, with the redaction report for the audit trail.
    public func preparedForEgress(using redactor: PrivacyRedactor) -> RedactedText {
        guard provenance.requiresRedactionBeforeEgress else {
            return RedactedText(text: text, report: RedactionReport(replacements: 0, categories: []))
        }
        return redactor.redactText(text)
    }
}
