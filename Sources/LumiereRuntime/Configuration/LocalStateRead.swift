import Foundation

/// A failed read is not proof of absence. Do not prepare a replacement for
/// configuration or onboarding data when access or I/O failed.
enum LocalStateRead {
    static func ifPresent(_ url: URL, read: (URL) throws -> Data = { try Data(contentsOf: $0) }) throws -> Data? {
        do {
            return try read(url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
    }
}
