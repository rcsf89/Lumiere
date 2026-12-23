import Foundation
import Testing
import VersaillesCore
import VersaillesRuntime

@Suite("Training is synthetic, bounded and has no execution port")
struct TrainingPreviewTests {
    @Test("The built-in exercise parses and only reports proposals and hypothetical policy")
    func builtInExercise() throws {
        let preview = try TrainingPreview.inspect(TrainingPreview.example)
        #expect(preview.malformed == 0)
        #expect(preview.proposed == 4)
        #expect(preview.hypotheticalAllow + preview.hypotheticalConfirm + preview.hypotheticalBlock == 4)
        #expect(preview.protectedFieldBlocks == 1)
        #expect(preview.localText.contains("SIMULAÇÃO"))
        #expect(preview.localText.contains("Ações executadas: 0"))
        #expect(!preview.localText.contains("Notebook"))
        #expect(!preview.localText.contains("sample"))
    }

    @Test("Action and malformed payloads never appear in the report")
    func doesNotEchoPrivateData() throws {
        let preview = try TrainingPreview.inspect("""
        type "sensitive-sample" @private-field
        open "private-app"
        open-url https://example.invalid/path?secret=hidden
        invalid-line private-transcript
        done
        open "late-action"
        """)
        #expect(preview.proposed == 3)
        #expect(preview.malformed == 2)
        for word in ["sensitive-sample", "private-field", "private-app", "example.invalid",
                     "secret=hidden", "private-transcript", "late-action"] {
            #expect(!preview.localText.contains(word))
        }
        #expect(preview.count(.text) == 1)
        #expect(preview.count(.navigation) == 2)
    }

    @Test("The offline parser refuses flags requesting live resources and mixed modes")
    func refusesLiveFlagsAndAmbiguity() throws {
        #expect(try TrainingOptions.parse([]).actionsFile == nil)
        #expect(try TrainingOptions.parse(["dummy", "--dry-run"], legacyDryRun: true).actionsFile == nil)
        let path = "C:\\Test\\test.txt"
        #expect(try TrainingOptions.parse(["--actions-file", path]).actionsFile == path)
        for flags in [["--model", "secret-model"], ["--base-url", "https://example.invalid"], ["--api-key-env", "KEY"],
                      ["--runtime"], ["--overlay"], ["--save-frames", "C:\\capture"],
                      ["--display", "1"], ["--app-pid", "3"], ["--response-file", "pretend.json"],
                      ["--actions-file", path, "--actions-file", path], ["--actions-file", "--overlay"],
                      ["--dry-run=true"], ["--DRY-RUN"]] {
            #expect(throws: TrainingError.self) { try TrainingOptions.parse(flags) }
            #expect(throws: TrainingError.self) { try TrainingOptions.parse(["dummy", "--dry-run"] + flags, legacyDryRun: true) }
        }
        #expect(throws: TrainingError.self) { try TrainingOptions.parse(["dummy", "--dry-run=true"], legacyDryRun: true) }
    }

    @Test("File arguments are bounded to ordinary absolute drive paths before native file checks")
    func localFilePathGrammar() throws {
        let prefix = try TrainingOptions.localDrivePrefixes("C:\\Users\\Test\\actions.txt")
        #expect(prefix == ["C:\\", "C:\\Users", "C:\\Users\\Test", "C:\\Users\\Test\\actions.txt"])
        for path in ["\\\\server\\share\\plan.txt", "\\\\.\\pipe\\input", "C:plan.txt", "plan.txt",
                     "C:\\temp\\..\\plan.txt", "C:\\NUL", "C:\\CON .txt", "C:\\COM¹.txt",
                     "C:\\plan.txt:stream", "C:\\plan.txt.", "C:\\temp\\", "C:\\bad\u{0}filename"] {
            #expect(throws: TrainingError.self) { try TrainingOptions.localDrivePrefixes(path) }
        }
    }

    @Test("Input limits reject rather than partially approving a plan")
    func bounds() {
        #expect(throws: TrainingError.self) {
            try TrainingPreview.inspect(String(repeating: "x", count: TrainingPreview.maxBytes + 1))
        }
        #expect(throws: TrainingError.self) {
            try TrainingPreview.inspect(String(repeating: "wait 1\n", count: TrainingPreview.maxLines + 1))
        }
    }
}
