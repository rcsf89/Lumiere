import Foundation
import Testing
import LumiereCore
@testable import LumiereRuntime

@Suite("Local state read and recovery")
struct LocalStateReadTests {
    private func fixtureDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("lumiere-state-recovery-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    @Test func missingErrorIsTheOnlyReadFailureThatAllowsDefaults() throws {
        let path = URL(fileURLWithPath: "fixture.json")
        for code in [CocoaError.Code.fileReadNoSuchFile, .fileNoSuchFile] {
            #expect(try LocalStateRead.ifPresent(path, read: { _ in throw CocoaError(code) }) == nil)
        }
        for code in [CocoaError.Code.fileReadNoPermission, .fileReadUnknown, .fileLocking] {
            do {
                _ = try LocalStateRead.ifPresent(path, read: { _ in throw CocoaError(code) })
                Issue.record("A failed read was treated as an absent file")
            } catch let error as CocoaError {
                #expect(error.code == code)
            }
        }
        // An existing zero-byte file is still data, never absence.
        #expect(try LocalStateRead.ifPresent(path, read: { _ in Data() }) == Data())
    }

    @Test func missingFileAndMissingParentMustRemainFirstRun() throws {
        let directory = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let missing = directory.appendingPathComponent("missing.json")
        let nested = directory.appendingPathComponent("not-created", isDirectory: true)
            .appendingPathComponent("providers.json")
        for path in [missing, nested] {
            #expect(try ConfigurationStore(fileURL: path).loadIfPresent() == nil)
            #expect(try OnboardingStateStore(fileURL: path).loadIfPresent() == nil)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    @Test func unreadableOrCorruptStateCannotBeMistakenForFirstRun() throws {
        let directory = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let wrongType = directory.appendingPathComponent("directory.json", isDirectory: true)
        try FileManager.default.createDirectory(at: wrongType, withIntermediateDirectories: false)
        #expect(throws: LumiereError.self) { try ConfigurationStore(fileURL: wrongType).loadIfPresent() }
        #expect(throws: LumiereError.self) { try OnboardingStateStore(fileURL: wrongType).loadIfPresent() }

        // Each read-only regression case has its own new file. Preparing these
        // fixtures must not depend on replacing a previously read Windows file.
        let fixtures: [(name: String, data: Data)] = [
            ("empty.json", Data()),
            ("malformed.json", Data("{".utf8)),
            ("unsupported-version.json", Data(#"{"version":99,"providers":[]}"#.utf8)),
        ]
        for fixture in fixtures {
            let present = directory.appendingPathComponent(fixture.name)
            let original = fixture.data
            try original.write(to: present, options: .withoutOverwriting)
            #expect(throws: LumiereError.self) { try ConfigurationStore(fileURL: present).loadIfPresent() }
            #expect(throws: LumiereError.self) { try OnboardingStateStore(fileURL: present).loadIfPresent() }
            #expect(try Data(contentsOf: present) == original)
        }
    }
}
