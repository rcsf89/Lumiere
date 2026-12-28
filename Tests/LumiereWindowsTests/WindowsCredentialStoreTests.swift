import Foundation
import Testing
import WinSDK
import LumiereCore
@testable import LumiereWindows

// No shared fixtures and no platform calls: this owns copies of synthetic bytes,
// never borrowed WinCred pointers. It accepts only the native record shape we use.
private final class FixtureWinCred: WindowsCredentialCalls, @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String: [BYTE]] = [:]
    private enum FixtureError: Error { case invalidRecord }

    private func key(_ target: [WCHAR]) -> String { String(decoding: target.dropLast(), as: UTF16.self) }
    func bytes(_ key: String) -> [BYTE]? { lock.withLock { entries[key] } }

    func read(_ target: [WCHAR], decode: (CREDENTIALW) -> Secret?) throws -> Secret? {
        guard let snapshot = bytes(key(target)) else { return nil }
        return snapshot.withUnsafeBufferPointer {
            var record = CREDENTIALW()
            record.CredentialBlobSize = DWORD($0.count)
            record.CredentialBlob = UnsafeMutablePointer(mutating: $0.baseAddress)
            return decode(record)
        }
    }

    func write(_ record: inout CREDENTIALW) throws {
        guard record.Type == DWORD(CRED_TYPE_GENERIC), record.Persist == DWORD(CRED_PERSIST_LOCAL_MACHINE),
              let target = record.TargetName, let user = record.UserName else { throw FixtureError.invalidRecord }
        let name = String(decodingCString: target, as: UTF16.self)
        let service = String(decodingCString: user, as: UTF16.self)
        guard name.hasPrefix(service + "/"), let blob = record.CredentialBlob else { throw FixtureError.invalidRecord }
        let copy = Array(UnsafeBufferPointer(start: blob, count: Int(record.CredentialBlobSize)))
        lock.withLock { entries[name] = copy }
    }

    func delete(_ target: [WCHAR]) throws {
        _ = lock.withLock { entries.removeValue(forKey: key(target)) }
    }
}

private enum CredentialChecks {
    // All values are invented fixtures. The helper distinguishes an absent/invalid
    // read from a changed payload without exposing either payload in test logs.
    static func verify(_ observed: Secret?, matches expected: String, sourceLocation: SourceLocation = #_sourceLocation) {
        guard let observed else {
            Issue.record("No decodable credential was returned", sourceLocation: sourceLocation)
            return
        }
        let matches = observed.reveal().utf8.elementsEqual(expected.utf8)
        #expect(matches, "Credential UTF-8 bytes differed (values omitted)", sourceLocation: sourceLocation)
    }

    static func fixture(_ store: WindowsCredentialStore, body: (SecretRef) async throws -> Void) async throws {
        let ref = SecretRef(name: "synthetic.\(UUID().uuidString)")
        do {
            try await body(ref)
        } catch {
            // Complete cleanup before returning, while preserving the original error.
            do { try await store.removeSecret(for: ref) } catch { Issue.record("Fixture cleanup failed") }
            throw error
        }
        try await store.removeSecret(for: ref)
    }

    static func roundTrip(_ store: WindowsCredentialStore) async throws {
        try await fixture(store) { ref in
            #expect(try await store.secret(for: ref) == nil)
            try await store.setSecret(Secret("first-value"), for: ref)
            verify(try await store.secret(for: ref), matches: "first-value")
            try await store.setSecret(Secret("second-value"), for: ref)
            verify(try await store.secret(for: ref), matches: "second-value")
            try await store.removeSecret(for: ref)
            #expect(try await store.secret(for: ref) == nil)
        }
    }

    static func missingKey(_ store: WindowsCredentialStore) async throws {
        try await fixture(store) { ref in
            #expect(try await store.secret(for: ref) == nil)
            try await store.removeSecret(for: ref)
        }
    }

    static func utf8Secret(_ store: WindowsCredentialStore) async throws {
        try await fixture(store) { ref in
            // Preserve the R6 multilingual fixture.
            let value = "s3nh4-p\u{e3}ssw\u{f6}rd-\u{1f510}-\u{fc}mlaut"
            try await store.setSecret(Secret(value), for: ref)
            verify(try await store.secret(for: ref), matches: value)
        }
    }
}

@Suite("WindowsCredentialStore isolated WinCred boundary")
struct SyntheticWindowsCredentialStoreTests {
    private func makeStore(_ vault: FixtureWinCred = FixtureWinCred()) -> WindowsCredentialStore {
        WindowsCredentialStore(service: "dev.lumiere.test.\(UUID().uuidString)", calls: vault)
    }
    @Test func roundTrip() async throws { try await CredentialChecks.roundTrip(makeStore()) }
    @Test func missingKey() async throws { try await CredentialChecks.missingKey(makeStore()) }
    @Test func utf8Secret() async throws { try await CredentialChecks.utf8Secret(makeStore()) }

    @Test("Native blob contains exact UTF-8 bytes, including embedded NUL")
    func exactBlob() async throws {
        let vault = FixtureWinCred()
        let store = makeStore(vault)
        let ref = SecretRef(name: "synthetic")
        let value = "e\u{301}\0\u{1f510}"
        try await store.setSecret(Secret(value), for: ref)
        let expected: [BYTE] = [0x65, 0xcc, 0x81, 0x00, 0xf0, 0x9f, 0x94, 0x90]
        let matches = vault.bytes(store.service + "/synthetic") == expected
        #expect(matches, "Native record bytes differed (values omitted)")
        CredentialChecks.verify(try await store.secret(for: ref), matches: value)
    }

    @Test("Concurrent services keep identical reference names isolated")
    func concurrentServices() async throws {
        let vault = FixtureWinCred()
        let ref = SecretRef(name: "same-reference")
        try await withThrowingTaskGroup(of: Void.self) { group in
            for i in 0..<32 {
                group.addTask {
                    let store = WindowsCredentialStore(service: "dev.lumiere.test.synthetic.\(i)", calls: vault)
                    let value = "synthetic-\(i)-\u{301}"
                    try await store.setSecret(Secret(value), for: ref)
                    await Task.yield()
                    CredentialChecks.verify(try await store.secret(for: ref), matches: value)
                    try await store.removeSecret(for: ref)
                    #expect(try await store.secret(for: ref) == nil)
                }
            }
            try await group.waitForAll()
        }
    }
}

// These are the original three native integration checks, NOT a mock substitute.
// Run WindowsCredentialStoreTests on an explicitly authorized disposable Windows
// account with LUMIERE_QA_DISPOSABLE_WINCRED=1 (also under full parallel load).
// Setting USERPROFILE alone does NOT isolate the signed-in user's Credential Manager.
@Suite("WindowsCredentialStore native integration",
       .enabled(if: ProcessInfo.processInfo.environment["LUMIERE_QA_DISPOSABLE_WINCRED"] == "1"))
struct WindowsCredentialStoreTests {
    private func makeStore() -> WindowsCredentialStore {
        WindowsCredentialStore(service: "dev.lumiere.test.\(UUID().uuidString)")
    }
    @Test("set, read, overwrite, delete round-trip")
    func roundTrip() async throws { try await CredentialChecks.roundTrip(makeStore()) }
    @Test("missing key reads nil and deletes without throwing")
    func missingKey() async throws { try await CredentialChecks.missingKey(makeStore()) }
    @Test("UTF-8 secrets round-trip intact")
    func utf8Secret() async throws { try await CredentialChecks.utf8Secret(makeStore()) }
}
