#if os(Windows)
import Foundation
import CWinStorage

enum WindowsPublication {
    struct Win32Error: Error { let code: UInt32 }

    static func write(_ data: Data, to url: URL, replace: Bool) throws {
        let directory = url.deletingLastPathComponent()
        let temporary = directory.appendingPathComponent(".\(UUID().uuidString).tmp")
        var stage: UnsafePointer<CChar>?
        let code = url.path.replacingOccurrences(of: "/", with: "\\").withCString(encodedAs: UTF16.self) { target in
            temporary.path.withCString(encodedAs: UTF16.self) { source in
                data.withUnsafeBytes { bytes in
                    lumiere_publish(target, source, bytes.baseAddress, bytes.count, replace ? 1 : 0, &stage)
                }
            }
        }
        guard code == 0 else {
            let reason: CocoaError.Code = switch code {
            case 5, 32: .fileWriteNoPermission
            case 80, 183: .fileWriteFileExists
            case 112: .fileWriteOutOfSpace
            default: .fileWriteUnknown
            }
            throw CocoaError(reason, userInfo: [
                NSUnderlyingErrorKey: Win32Error(code: code),
                NSURLErrorKey: url,
                "WindowsPublicationStage": stage.map { String(cString: $0) } ?? "unknown"
            ])
        }
    }
}
#endif
