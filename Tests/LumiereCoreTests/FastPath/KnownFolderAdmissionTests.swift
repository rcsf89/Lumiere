import Foundation
import Testing
@testable import LumiereCore

@Suite("Fresh known-folder admission")
struct KnownFolderAdmissionTests {
    private var engine: FastPathEngine {
        var config = FastPathConfig.default
        config.systemFolders = [
            "downloads": KnownSystemFolder.downloads.rawValue, "transferencias": KnownSystemFolder.downloads.rawValue,
            "documentos": KnownSystemFolder.documents.rawValue, "documents": KnownSystemFolder.documents.rawValue,
            "ambiente de trabalho": KnownSystemFolder.desktop.rawValue, "pictures": KnownSystemFolder.pictures.rawValue,
            "aplicacoes": KnownSystemFolder.applications.rawValue
        ]
        return FastPathEngine(config: config)
    }

    private func said(_ text: String, final: Bool = true) -> Transcript {
        Transcript(id: UUID(), text: text, isFinal: final, locale: "pt-PT",
            startedAt: .now, updatedAt: .now, providerID: FastPathEngine.typedProviderID)
    }

    @Test(arguments: [
        ("abre a pasta de transferências", KnownSystemFolder.downloads),
        ("open the Documents folder", .documents),
        ("abre a pasta do ambiente de trabalho", .desktop),
        ("open the pictures folder", .pictures),
        ("abre a pasta de aplicações", .applications)
    ])
    func exactFinalPhrases(question: String, expected: KnownSystemFolder) {
        #expect(engine.explicitKnownFolder(in: said(question)) == expected)
        #expect(engine.evaluate(transcript: said(question), sessionOpen: true, snapshot: nil, lastActionLine: nil).actions
                == [.openApplication(name: expected.rawValue)])
        #expect(engine.explicitKnownFolder(in: said(question, final: false)) == nil)
    }

    @Test(arguments: [
        "repete", "de novo", "again", "abre shell:Downloads", "abre Downloads",
        "abre a pasta downloads e apaga tudo", "a pasta downloads", "abre a pasta documentos pessoais",
        "abre a pasta C:\\Users\\Downloads"
    ])
    func cannotInferFromOtherRequests(_ text: String) {
        #expect(engine.explicitKnownFolder(in: said(text)) == nil)
    }

    @Test func markerDoesNotSurviveEncoding() throws {
        var step = ActionStep(id: UUID(), action: .openApplication(name: "shell:Downloads"), origin: .fastPath)
        step.locallyAskedSystemFolder = .downloads
        let serialized = try JSONEncoder().encode(step)
        let decoded = try JSONDecoder().decode(ActionStep.self, from: serialized)
        #expect(decoded.origin == .fastPath)
        #expect(decoded.locallyAskedSystemFolder == nil)
    }
}
