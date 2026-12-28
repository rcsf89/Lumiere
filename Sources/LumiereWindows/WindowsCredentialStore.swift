import Foundation
import WinSDK
import LumiereCore
import LumierePlatform

// Synchronous by design: WinCred pointers cannot escape the owning buffer.
// The public initializer always uses native WinCred; the internal seam is for tests.
protocol WindowsCredentialCalls: Sendable {
    func read(_ target: [WCHAR], decode: (CREDENTIALW) -> Secret?) throws -> Secret?
    func write(_ record: inout CREDENTIALW) throws
    func delete(_ target: [WCHAR]) throws
}

private struct SystemWindowsCredentialCalls: WindowsCredentialCalls {
    func read(_ target: [WCHAR], decode: (CREDENTIALW) -> Secret?) throws -> Secret? {
        var credential: UnsafeMutablePointer<CREDENTIALW>?
        let failure: DWORD? = target.withUnsafeBufferPointer {
            CredReadW($0.baseAddress, DWORD(CRED_TYPE_GENERIC), 0, &credential) ? nil : GetLastError()
        }
        if let code = failure {
            if code == DWORD(ERROR_NOT_FOUND) { return nil }
            throw LumiereError.system(operation: "credential.read", code: Int32(bitPattern: code))
        }
        guard let credential else { throw LumiereError.system(operation: "credential.read", code: 0) }
        defer { CredFree(credential) }
        return decode(credential.pointee)
    }

    func write(_ record: inout CREDENTIALW) throws {
        // Capture GetLastError on the same thread, immediately on failure.
        guard CredWriteW(&record, 0) else {
            throw LumiereError.system(operation: "credential.write", code: Int32(bitPattern: GetLastError()))
        }
    }

    func delete(_ target: [WCHAR]) throws {
        let failure: DWORD? = target.withUnsafeBufferPointer {
            CredDeleteW($0.baseAddress, DWORD(CRED_TYPE_GENERIC), 0) ? nil : GetLastError()
        }
        if let code = failure, code != DWORD(ERROR_NOT_FOUND) {
            throw LumiereError.system(operation: "credential.delete", code: Int32(bitPattern: code))
        }
    }
}

/// Secret storage backed by Windows Credential Manager (WinCred).
/// Targets use "<service>/<ref.name>"; payloads are UTF-8. Never log them.
public struct WindowsCredentialStore: SecretStore, Sendable {
    public let service: String
    private let calls: any WindowsCredentialCalls

    public init(service: String = "dev.lumiere.secrets") {
        self.init(service: service, calls: SystemWindowsCredentialCalls())
    }

    init(service: String, calls: any WindowsCredentialCalls) {
        self.service = service
        self.calls = calls
    }

    private func targetName(for ref: SecretRef) -> String {
        "\(service)/\(ref.name)"
    }

    public func secret(for ref: SecretRef) async throws -> Secret? {
        try calls.read(wideString(targetName(for: ref))) { record in
            guard record.CredentialBlobSize > 0, let blob = record.CredentialBlob else { return nil }
            let bytes = UnsafeBufferPointer(start: blob, count: Int(record.CredentialBlobSize))
            guard let text = String(bytes: bytes, encoding: .utf8), !text.isEmpty else { return nil }
            return Secret(text)
        }
    }

    public func setSecret(_ secret: Secret, for ref: SecretRef) async throws {
        let utf8 = Array(secret.reveal().utf8)
        var target = wideString(targetName(for: ref))
        var userName = wideString(service)
        try target.withUnsafeMutableBufferPointer { targetBuffer in
            try userName.withUnsafeMutableBufferPointer { userBuffer in
                try utf8.withUnsafeBufferPointer { blobBuffer in
                    var record = CREDENTIALW()
                    record.Type = DWORD(CRED_TYPE_GENERIC)
                    record.Persist = DWORD(CRED_PERSIST_LOCAL_MACHINE)
                    record.TargetName = targetBuffer.baseAddress
                    record.UserName = userBuffer.baseAddress
                    record.CredentialBlobSize = DWORD(blobBuffer.count)
                    record.CredentialBlob = UnsafeMutablePointer<BYTE>(mutating: blobBuffer.baseAddress)
                    try calls.write(&record)
                }
            }
        }
    }

    public func removeSecret(for ref: SecretRef) async throws {
        try calls.delete(wideString(targetName(for: ref)))
    }
}
