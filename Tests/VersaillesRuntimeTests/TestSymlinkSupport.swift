import Foundation

/// Attempts to create a symbolic link, returning `false` on Windows when the process
/// lacks `SeCreateSymbolicLinkPrivilege` (`ERROR_PRIVILEGE_NOT_HELD`, Win32 error 1314).
/// Any other error is rethrown.
func createSymbolicLinkIfPermitted(at url: URL, withDestinationURL destination: URL) throws -> Bool {
    do {
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: destination)
        return true
    } catch {
        #if os(Windows)
        if isWindowsSymlinkPrivilegeError(error) {
            return false
        }
        #endif
        throw error
    }
}

func createSymbolicLinkIfPermitted(atPath path: String, withDestinationPath destinationPath: String) throws -> Bool {
    do {
        try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: destinationPath)
        return true
    } catch {
        #if os(Windows)
        if isWindowsSymlinkPrivilegeError(error) {
            return false
        }
        #endif
        throw error
    }
}

#if os(Windows)
private func isWindowsSymlinkPrivilegeError(_ error: any Error) -> Bool {
    let description = String(describing: error)
    let debugDescription = String(reflecting: error)
    if description.contains("Win32Error(code: 1314)")
        || debugDescription.contains("Win32Error(code: 1314)")
        || description.contains("ERROR_PRIVILEGE_NOT_HELD")
    {
        return true
    }
    let nsError = error as NSError
    if nsError.code == 1314 {
        return true
    }
    if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? any Error {
        return isWindowsSymlinkPrivilegeError(underlying)
    }
    return false
}
#endif
