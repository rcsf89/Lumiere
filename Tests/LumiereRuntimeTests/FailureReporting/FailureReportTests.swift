import Foundation
import Testing
@testable import LumiereRuntime
import LumiereCore
import LumierePlatform

@Suite("FailureReport")
struct FailureReportTests {
    @Test func webDestinationsNeverAppearInDiagnosticMessagesOrComments() throws {
        let raw = "https://fixture-account:fixture-password@example.invalid/notes?q=fixture-search#fixture-fragment"
        let encoded = try #require(raw.addingPercentEncoding(withAllowedCharacters: .alphanumerics))
        let twice = try #require(encoded.addingPercentEncoding(withAllowedCharacters: .alphanumerics))
        for value in [raw, encoded, twice, "%GG " + encoded, "HTTPS://example.invalid/?p=fixture"] {
            #expect(FailureReportRedaction.message("Navigation failed: " + value) == "<redacted-content>")
            #expect(FailureReportRedaction.comment(value) == "<redacted-content>")
        }
        #expect(FailureReportRedaction.message("Cache warmed: 95%") == "Cache warmed: 95%")
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("lumiere-failure-report-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func environment() -> FailureReportEnvironment {
        FailureReportEnvironment(
            appVersion: "2.0.0",
            systemName: "macOS",
            systemVersion: "27.3.0",
            localeIdentifier: "pt-BR",
            macModel: "Mac16,1"
        )
    }

    @Test func packageContainsMetadataLatestErrorsCleanCommentAndAttachment() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FailureLogStore(directoryURL: directory, appVersion: "2.0.0", isEnabled: true)
        for index in 0..<5 {
            try await store.record(area: .planner, code: "error_\(index)", message: "Failure \(index)")
        }
        let builder = FailureReportBuilder(store: store, environment: environment(), maximumErrorCount: 3)

        let package = try await builder.makePackage(comment: "Contato pessoa@example.com /Users/maria/privado.txt")
        #expect(package.environment.appVersion == "2.0.0")
        #expect(package.environment.systemVersion == "27.3.0")
        #expect(package.environment.localeIdentifier == "pt-BR")
        #expect(package.environment.macModel == "Mac16,1")
        #expect(package.errors.map(\.code) == ["error_2", "error_3", "error_4"])
        #expect(package.comment?.contains("pessoa@example.com") == false)
        #expect(package.comment?.contains("maria") == false)
        #expect(package.logAttachment?.text.contains("error_4") == true)
        #expect(package.logAttachment?.byteCount ?? .max <= FailureLogAttachment.maximumBytes)

        let preview = try package.preview()
        #expect(preview.contains("Mac16,1"))
        #expect(!preview.contains("pessoa@example.com"))
        #expect(!preview.contains("maria"))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(FailureReportPackage.self, from: package.encoded())
        #expect(decoded.environment == package.environment)
        #expect(decoded.errors.map(\.code) == package.errors.map(\.code))
        #expect(decoded.comment == package.comment)
        #expect(decoded.logAttachment == package.logAttachment)
        #expect(abs(decoded.createdAt.timeIntervalSince(package.createdAt)) < 1)
    }

    @Test func diagnosticFreeTextDoesNotLeakMultiwordCredentials() {
        for text in ["Palavra-passe: frase privada de exemplo", "Password is phrase with private words", "PIN = segredo de exemplo"] {
            #expect(FailureReportRedaction.message(text) == "<redacted-content>")
            #expect(FailureReportRedaction.comment(text) == "<redacted-content>")
        }
    }

    @Test func preparedReportPreviewMatchesBodyAndRejectsOversize() throws {
        let package = FailureReportPackage(
            createdAt: Date(timeIntervalSince1970: 0),
            environment: environment(),
            errors: [],
            comment: "Safe comment",
            logAttachment: nil
        )
        let prepared = try PreparedFailureReport(package: package)
        #expect(Data(prepared.preview().utf8) == prepared.body)
        #expect(prepared.package.comment == "Safe comment")
        #expect(throws: LumiereError.self) {
            try PreparedFailureReport(package: package, maximumBytes: 10)
        }
    }

    @Test func decodingReappliesRedactionAndValidatesAttachment() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let hostileEntry = Data(#"{"occurredAt":"2026-01-01T00:00:00Z","appVersion":"1","area":"other","code":"x","message":"pessoa@example.com /Users/maria/secret.txt"}"#.utf8)
        let entry = try decoder.decode(FailureLogEntry.self, from: hostileEntry)
        #expect(!entry.message.contains("pessoa@example.com"))
        #expect(!entry.message.contains("maria"))
        #expect(!entry.message.contains("secret.txt"))

        let hostileAttachment = Data(#"{"filename":"lumiere-errors.log","mediaType":"application/x-ndjson","text":"pessoa@example.com /Users/maria/secret.txt"}"#.utf8)
        #expect(throws: Error.self) {
            try decoder.decode(FailureLogAttachment.self, from: hostileAttachment)
        }

        let wrongFilename = Data(#"{"filename":"/Users/maria/secret.txt","mediaType":"application/x-ndjson","text":"safe"}"#.utf8)
        #expect(throws: DecodingError.self) {
            try decoder.decode(FailureLogAttachment.self, from: wrongFilename)
        }
    }

    @Test func stringsFollowSystemLanguageAndExposeFutureUI() {
        let portuguese = ["pt-BR", "en"]
        let english = ["en-US", "pt-BR"]
        #expect(FailureReportStrings.consentTitle(preferredLanguages: portuguese) == "Guardar registros de erro neste Mac?")
        #expect(FailureReportStrings.consentTitle(preferredLanguages: english) == "Keep error logs on this Mac?")
        #expect(FailureReportStrings.previewTitle(preferredLanguages: portuguese) == "Revise antes de copiar ou salvar")
        #expect(FailureReportStrings.previewTitle(preferredLanguages: english) == "Review before copying or saving")
        #expect(FailureReportStrings.reportAction(preferredLanguages: english) == "Report a problem")
    }
}
