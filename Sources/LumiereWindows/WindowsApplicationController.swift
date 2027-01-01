import Foundation
import Dispatch
import WinSDK
import LumiereCore
import LumierePlatform
import LumiereRuntime
import CWinNative

/// Application launching/activation on Windows.
///
/// `open(application:)` accepts a display/executable *name only* — never a
/// command line. Names with shell metacharacters are refused, and the name
/// must resolve through the installed-app catalog (registry `App Paths`,
/// then Start Menu shortcuts); only the resolved path is launched, with no
/// appended parameters. URLs are restricted to http/https/mailto: the
/// gate's scheme policy was written for macOS handlers, and Windows notably
/// offers `file:`, `ms-msdt:` and friends to ShellExecute.
public final class WindowsApplicationController: ForegroundVerifiedApplicationController, @unchecked Sendable {
    /// A catalog-resolved application, ready to launch without arguments.
    public struct ResolvedApplication: Sendable {
        public var path: String
        public var displayName: String
        public var isShortcut: Bool
    }

    private let lock = NSLock()
    private var cachedCatalog: [String: ResolvedApplication]?

    private let hostPolicy: WindowsInputHostPolicy

    public init(hostPolicy: WindowsInputHostPolicy = .requiresHost) { self.hostPolicy = hostPolicy }

    /// Resolves a bare application name to its installed path, or nil when
    /// the name is not a plain catalogued application name. A full path to an
    /// existing `.exe`/`.lnk` is accepted as-is: the FastPath hands us the
    /// installed app's `bundleID`, which on Windows is its path.
    public func resolveApplication(_ name: String) -> ResolvedApplication? {
        let trimmed = applicationPath(ofIdentity: name.trimmingCharacters(in: .whitespacesAndNewlines))
        let loweredPath = trimmed.lowercased()
        if (loweredPath.hasSuffix(".exe") || loweredPath.hasSuffix(".lnk")),
           FileManager.default.fileExists(atPath: trimmed) {
            return ResolvedApplication(
                path: trimmed,
                displayName: executableStem(ofPath: trimmed),
                isShortcut: loweredPath.hasSuffix(".lnk")
            )
        }
        guard Self.isPlainApplicationName(trimmed) else { return nil }
        return Self.resolveCatalogApplication(trimmed, in: catalog())
    }

    /// Keep cross-platform spoken aliases, but never let a macOS bundle
    /// override an exact installed Windows application name (e.g. Calculator).
    static let catalogAliases = AppNameMatcher.defaultAliases.filter { !$0.value.hasPrefix("com.apple.") }

    static func resolveCatalogApplication(_ name: String, in catalog: [String: ResolvedApplication]) -> ResolvedApplication? {
        guard isPlainApplicationName(name) else { return nil }
        let lowered = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let stem = officeStem(for: lowered) {
            return officeExecutable(stem: stem, in: catalog)
        }
        // The router emits the installed app's friendly name, which can
        // differ from the raw registry key or the shortcut's filename.
        // Match it exactly here, never using a second fuzzy/partial lookup.
        let apps = installedApplications(in: catalog)
        let primary = apps.filter { $0.displayName.lowercased() == lowered }
        let alternate = apps.filter { app in app.alternateNames.contains { $0.lowercased() == lowered } }
        let named = primary.isEmpty ? alternate : primary
        if !named.isEmpty {
            guard named.count == 1, let app = named.first else { return nil }
            return ResolvedApplication(path: app.path, displayName: app.displayName, isShortcut: app.path.lowercased().hasSuffix(".lnk"))
        }
        let candidates = [lowered, lowered.hasSuffix(".exe") ? lowered : lowered + ".exe"]
        for candidate in candidates {
            if let hit = catalog[candidate],
               apps.contains(where: { applicationIdentity(ofPath: $0.path) == applicationIdentity(ofPath: hit.path) }) { return hit }
        }
        return nil
    }

    /// The person's folders the grammar opens by name, by the shell's own names for them.
    static let systemFolders: [String: String] = {
        let spoken: [String: [String]] = [
            "shell:Downloads": ["downloads", "download", "transferencias"],
            "shell:Personal": ["documentos", "documents"],
            "shell:Desktop": ["mesa", "area de trabalho", "ambiente de trabalho", "desktop"],
            "shell:My Pictures": ["imagens", "fotos", "pictures"],
            "shell:AppsFolder": ["aplicativos", "aplicacoes", "apps", "applications"],
        ]
        return Dictionary(uniqueKeysWithValues: spoken.flatMap { folder, names in names.map { ($0, folder) } })
    }()

    public func open(application: String) async throws -> AppRef {
        try await openAndVerify(application: application).app
    }

    package func openAndVerify(application: String) async throws -> (app: AppRef, window: WindowCaptureIdentity) {
        if KnownSystemFolder(rawValue: application) != nil {
            // A raw shell token is never enough authority (including from the CLI
            // planner). The local folder grammar uses the typed receipt route.
            throw LumiereError.invalidInput("Known folders require an explicit local folder request")
        }
        guard let resolved = resolveApplication(application) else {
            throw LumiereError.invalidInput("Application is not a plain catalogued name: \(application)")
        }
        let target = resolved.isShortcut ? nativeString(lumiere_win_shortcut_target(resolved.path)) : resolved.path
        try Task.checkCancellation()
        if resolved.isShortcut { try shellExecute(resolved.path) }
        else { _ = try launchExecutable(resolved.path) }
        // Never retry after dispatch. The launcher PID may already be gone.
        guard let target else { throw InputDispatchUncertainty.effectUnconfirmed }
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        var previous: WindowCaptureIdentity?
        while !Task.isCancelled, ContinuousClock.now < deadline {
            let current = Self.readForeground(target: target)
            if let current, previous == current.identity {
                return (AppRef(bundleID: applicationIdentity(ofPath: current.path),
                              name: resolved.displayName, pid: current.identity.pid), current.identity)
            }
            previous = current?.identity
            do { try await Task.sleep(for: .milliseconds(75)) } catch { break }
        }
        throw InputDispatchUncertainty.effectUnconfirmed
    }

    static func matchesTarget(_ target: String, image: String,
                              systemDirectory: String? = nil,
                              applicationUserModelID: String? = nil) -> Bool {
        let expected = target.lowercased(), actual = image.lowercased()
        guard expected.hasSuffix(".exe"), expected.contains("\\"), !expected.contains("\\..\\"),
              !actual.contains("\\..\\") else { return false }
        if expected == actual { return !expected.hasSuffix("\\launcher.exe") }
        // Windows 11 can redirect the genuine System32 Notepad launcher to
        // the packaged Notepad. Require the OS-reported process AUMID from
        // the same process handle as the image, never an executable name,
        // claimed window property, arbitrary package or guessed install path.
        if let systemDirectory,
           expected == systemDirectory.lowercased() + "\\notepad.exe",
           actual.hasSuffix("\\notepad.exe"),
           applicationUserModelID?.lowercased() == "microsoft.windowsnotepad_8wekyb3d8bbwe!app" {
            return true
        }
        // Opera's launcher can hand off to an existing browser. Accept only
        // opera.exe within this installation, optionally in a version directory.
        guard let separator = expected.lastIndex(of: "\\") else { return false }
        let root = String(expected[..<separator])
        guard let directory = root.split(separator: "\\").last,
              ["opera", "opera gx", "opera stable"].contains(String(directory)),
              ["launcher.exe", "opera.exe"].contains(String(expected[expected.index(after: separator)...])),
              actual.hasPrefix(root + "\\") else { return false }
        let parts = actual.dropFirst(root.count + 1).split(separator: "\\", omittingEmptySubsequences: false)
        guard parts.last == "opera.exe" else { return false }
        if parts.count == 1 { return true }
        guard parts.count == 2 else { return false }
        let version = parts[0].split(separator: ".", omittingEmptySubsequences: false)
        return version.count == 4 && version.allSatisfy { !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }
    }

    private static func trustedSystemDirectory() -> String? {
        var buffer = [WCHAR](repeating: 0, count: 1024)
        let size = GetSystemDirectoryW(&buffer, UINT(buffer.count))
        guard size > 0, Int(size) < buffer.count else { return nil }
        return String(decoding: buffer[..<Int(size)], as: UTF16.self)
    }

    private static func launchProcessIdentity(pid: Int32) -> (path: String, aumid: String?)? {
        guard pid > 0, let handle = OpenProcess(DWORD(PROCESS_QUERY_LIMITED_INFORMATION), false, DWORD(bitPattern: pid)) else {
            return nil
        }
        defer { _ = CloseHandle(handle) }
        var image = [WCHAR](repeating: 0, count: 1024)
        var imageSize = DWORD(image.count)
        guard QueryFullProcessImageNameW(handle, 0, &image, &imageSize), imageSize > 0,
              Int(imageSize) < image.count else { return nil }
        let path = String(decoding: image[..<Int(imageSize)], as: UTF16.self)
        var identity = [WCHAR](repeating: 0, count: 512)
        var identitySize = UINT32(identity.count)
        let status = GetApplicationUserModelId(handle, &identitySize, &identity)
        guard status == 0, identitySize > 1, Int(identitySize) <= identity.count else { return (path, nil) }
        let aumid = String(decoding: identity.prefix(while: { $0 != 0 }), as: UTF16.self)
        return (path, aumid)
    }

    private static func readForeground(target: String) -> (identity: WindowCaptureIdentity, path: String)? {
        guard let window = foregroundWindow(), window.pid > 0, window.isVisible,
              let process = launchProcessIdentity(pid: window.pid),
              matchesTarget(target, image: process.path, systemDirectory: trustedSystemDirectory(),
                            applicationUserModelID: process.aumid) else { return nil }
        let path = process.path
        let identity = WindowCaptureIdentity(pid: window.pid, token: handleValue(window.handle), frame: window.frame)
        guard isExactForegroundWindow(identity) else { return nil }
        return (identity, path)
    }

    // MARK: - Independently verified known-folder navigation

    private static let knownFolderReads = WindowsSnapshotReadLane()

    private final class FolderProof: @unchecked Sendable {
        let handle: UnsafeMutableRawPointer
        init(_ handle: UnsafeMutableRawPointer) { self.handle = handle }
        deinit { lumiere_win_known_folder_free(handle) }
    }

    private struct FolderStamp: Sendable {
        let identity: WindowCaptureIdentity
        let left: Int32
        let top: Int32
        let right: Int32
        let bottom: Int32

        static func current() -> Self? {
            // Metadata only: do not ask for a title, tree or directory contents.
            guard WindowsInteractiveDesktop.isCurrent(), let hwnd = GetForegroundWindow(),
                  IsWindowVisible(hwnd), !IsIconic(hwnd), GetAncestor(hwnd, UINT(GA_ROOT)) == hwnd else { return nil }
            var pid: DWORD = 0
            var rect = RECT()
            guard GetWindowThreadProcessId(hwnd, &pid) != 0, pid > 0, pid <= DWORD(Int32.max),
                  GetWindowRect(hwnd, &rect), rect.right > rect.left, rect.bottom > rect.top else { return nil }
            let identity = WindowCaptureIdentity(pid: Int32(pid), token: handleValue(hwnd),
                frame: Rect(x: Double(rect.left), y: Double(rect.top),
                            width: Double(rect.right) - Double(rect.left),
                            height: Double(rect.bottom) - Double(rect.top)))
            guard isExactForegroundWindow(identity) else { return nil }
            return Self(identity: identity, left: rect.left, top: rect.top, right: rect.right, bottom: rect.bottom)
        }

        // Wait for Explorer to become foreground without asking unrelated
        // foreground windows or other Explorer frames for their locations.
        var looksLikeExplorer: Bool {
            guard isExactForegroundWindow(identity), let hwnd = GetForegroundWindow(),
                  handleValue(hwnd) == identity.token else { return false }
            var name = [WCHAR](repeating: 0, count: 128)
            let count = name.withUnsafeMutableBufferPointer {
                GetClassNameW(hwnd, $0.baseAddress, Int32($0.count))
            }
            guard count > 0, count < 127 else { return false }
            let value = String(decoding: name.prefix(Int(count)), as: UTF16.self)
            return value == "CabinetWClass" || value == "ExploreWClass"
        }
    }

    private static func folderCode(_ folder: KnownSystemFolder) -> Int32? {
        switch folder {
        case .downloads: 0
        case .documents: 1
        case .desktop: 2
        case .pictures: 3
        case .applications: nil
        }
    }

    private static func folderLocation(_ code: Int32) -> WindowsKnownFolderOpening.Location {
        switch code {
        case 1: .different
        case 2: .requested
        default: .unavailable
        }
    }

    private static func validInitialFolderWindow(_ identity: WindowCaptureIdentity) -> Bool {
        guard !Task.isCancelled, WindowsInteractiveDesktop.isCurrent(), isExactForegroundWindow(identity) else { return false }
        if let scope = ActionWindowContext.current { return scope.identity == identity }
        // The user explicitly requested screenless navigation; the exact
        // foreground metadata acquired for that request is still mandatory.
        return true
    }

    fileprivate func open(knownFolder: KnownSystemFolder, lease: WindowsInputActionLease) async -> KnownFolderOpenResult {
        guard let code = Self.folderCode(knownFolder) else { return .unsupported }
        let readAdmission = lease.readFence()
        return await WindowsKnownFolderOpening.run(folder: knownFolder,
            admissionCurrent: { (try? lease.verify()) != nil }, prepare: { [self] in
            try lease.verify()
            try hostPolicy.validateActionWindow()
            guard let stamp = FolderStamp.current(), Self.validInitialFolderWindow(stamp.identity) else {
                throw InputDispatchRefusal.windowChanged
            }
            let prepared: WindowsKnownFolderOpening.Preparation<FolderProof> = try await Self.knownFolderReads.read { [readAdmission] in
                // A takeover/lock can arrive between queuing the read and
                // starting native COM. No stale read enters the provider.
                guard readAdmission() else { throw CancellationError() }
                var state: Int32 = 0
                guard let handle = lumiere_win_known_folder_prepare(code, UInt(bitPattern: stamp.identity.token),
                    stamp.identity.pid, stamp.left, stamp.top, stamp.right, stamp.bottom, &state) else {
                    throw InputDispatchRefusal.windowChanged
                }
                return .init(proof: FolderProof(handle), initialWindow: stamp.identity, location: Self.folderLocation(state))
            }
            return prepared
        }, validateInitial: { identity in
            Self.validInitialFolderWindow(identity)
        }, dispatchOnce: { [self] initial in
            // No dispatch is ever performed by the bounded COM lane. A late
            // read cannot issue any operation. Retest the original exact HWND
            // at the actual existing host-policy boundary.
            do { try hostPolicy.authorize(pointer: false) } catch { return .notSent }
            var file = wideString(knownFolder.rawValue)
            guard Self.validInitialFolderWindow(initial) else { return .notSent }
            // Final synchronous one-way session and physical revision fence,
            // after the possibly slow host/foreground verification.
            do { try lease.verify() } catch { return .notSent }
            let result = file.withUnsafeMutableBufferPointer { buffer in
                ShellExecuteW(nil, nil, buffer.baseAddress, nil, nil, Int32(SW_SHOWNORMAL))
            }
            guard let result, Int(bitPattern: UnsafeRawPointer(result)) > 32 else { return .unknownAfterDispatch }
            return .accepted
        }, observeAfter: { proof in
            // One shell request only. Wait for the active view and observe it
            // read-only within a single overall budget. A timed-out lane is
            // left occupied until its actual COM call ends; no worker queues.
            let started = DispatchTime.now().uptimeNanoseconds
            let budget: UInt64 = 3_000_000_000
            for _ in 0..<12 {
                try lease.verify()
                try Task.checkCancellation()
                try WindowsInteractiveDesktop.requireCurrent()
                let elapsed = DispatchTime.now().uptimeNanoseconds - started
                guard elapsed < budget else { return nil }
                if let stamp = FolderStamp.current(), stamp.looksLikeExplorer {
                    let milliseconds = Int(min(2_000, (budget - elapsed) / 1_000_000))
                    guard milliseconds > 0 else { return nil }
                    let answer = try await Self.knownFolderReads.read(within: .milliseconds(milliseconds)) { [readAdmission] in
                        guard readAdmission() else { throw CancellationError() }
                        return lumiere_win_known_folder_verify(UnsafeRawPointer(proof.handle), UInt(bitPattern: stamp.identity.token),
                            stamp.identity.pid, stamp.left, stamp.top, stamp.right, stamp.bottom)
                    }
                    try lease.verify()
                    guard DispatchTime.now().uptimeNanoseconds - started < budget,
                          !Task.isCancelled, WindowsInteractiveDesktop.isCurrent(), isExactForegroundWindow(stamp.identity)
                    else { return nil }
                    switch Self.folderLocation(answer) {
                    case .unavailable: return nil
                    case .requested:
                        // Native proof established the actual Explorer process
                        // and active view. No private path is put in AppRef.
                        return .init(location: .requested, window: stamp.identity,
                                     application: AppRef(bundleID: nil, name: "explorer", pid: stamp.identity.pid))
                    case .different: break // still loading; observe only, never dispatch
                    }
                }
                try await Task.sleep(for: .milliseconds(150))
            }
            return nil
        }, validateObserved: { identity in
            !Task.isCancelled && WindowsInteractiveDesktop.isCurrent() && isExactForegroundWindow(identity)
        })
    }

    public func open(url: URL) async throws {
        guard let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) else {
            throw LumiereError.invalidInput("URL scheme is not allowed on Windows: \(url.scheme ?? "none")")
        }
        try shellExecute(url.absoluteString)
    }

    /// Opens `url` inside `application` when it resolves to a known browser
    /// executable and the URL is safe to embed in a command line; otherwise
    /// falls back to the default handler.
    public func open(url: URL, with application: AppRef) async throws {
        guard let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) else {
            throw LumiereError.invalidInput("URL scheme is not allowed on Windows: \(url.scheme ?? "none")")
        }
        if let browserPath = browserExecutablePath(for: application), Self.isSafeCommandLineURL(url) {
            try launchWithURL(browserPath, url: url.absoluteString)
            return
        }
        try shellExecute(url.absoluteString)
    }

    /// The system's default web browser: the app that opens an https address.
    @Sendable static func defaultBrowser() -> FastPathApplication? {
        guard let path = nativeString(lumiere_win_default_browser()),
              KnownApplications.isBrowser(path) else { return nil }
        return FastPathApplication(displayName: knownApplications[executableStem(ofPath: path).lowercased()]?.0
            ?? executableStem(ofPath: path), bundleID: applicationIdentity(ofPath: path))
    }

    /// Identifiers of the applications with a window open.
    static func openIdentities() -> Set<String> {
        Set(Set(collectWindows().filter { $0.isVisible }.map(\.pid)).compactMap { processAppRef(pid: $0).bundleID })
    }

    /// By the program's file name: what the catalog opens may be a launcher or a shortcut of the program that runs.
    @Sendable static func isRunning(bundleID: String) -> Bool? {
        let asked = executableStem(ofPath: bundleID).lowercased()
        return openIdentities().contains { executableStem(ofPath: $0) == asked }
    }

    /// Resolves the AppRef to a browser .exe path. `bundleID` identifies its
    /// executable; other AppRefs resolve through the catalog by name.
    private func browserExecutablePath(for app: AppRef) -> String? {
        func isBrowserPath(_ path: String) -> Bool {
            path.lowercased().hasSuffix(".exe") && KnownApplications.isBrowser(path)
        }
        if let path = app.bundleID.map(applicationPath(ofIdentity:)), isBrowserPath(path) {
            return path
        }
        for candidate in [app.name, app.bundleID].compactMap({ $0 }) {
            if let resolved = resolveApplication(candidate), isBrowserPath(resolved.path) {
                return resolved.path
            }
        }
        return nil
    }

    /// A URL safe to place inside a quoted command-line argument: no double
    /// quotes and no control characters.
    private static func isSafeCommandLineURL(_ url: URL) -> Bool {
        let text = url.absoluteString
        return !text.contains("\"")
            && !text.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    /// Launches `exePath` with the URL as its single argument via
    /// CreateProcessW; browsers accept `"<url>"` on the command line.
    private func launchWithURL(_ exePath: String, url: String) throws {
        try hostPolicy.authorize(pointer: false)
        var commandLine = wideString("\"\(exePath)\" \"\(url)\"")
        var startupInfo = STARTUPINFOW()
        startupInfo.cb = DWORD(MemoryLayout<STARTUPINFOW>.size)
        var processInfo = PROCESS_INFORMATION()
        let created = commandLine.withUnsafeMutableBufferPointer { buffer in
            CreateProcessW(nil, buffer.baseAddress, nil, nil, false, 0, nil, nil, &startupInfo, &processInfo)
        }
        guard created else {
            throw LumiereError.system(operation: "openURL.withApplication", code: lastWin32Error())
        }
        if let thread = processInfo.hThread { _ = CloseHandle(thread) }
        if let process = processInfo.hProcess { _ = CloseHandle(process) }
    }

    public func activate(_ app: AppRef) async throws {
        guard let window = largestVisibleWindow(pid: app.pid) else {
            throw LumiereError.system(operation: "activateApplication", code: 0)
        }
        try hostPolicy.authorize(pointer: false)
        _ = SetForegroundWindow(window.handle)
        // Windows denies foreground activation to background processes; when
        // denied the foreground stays elsewhere. Surface that as an error
        // instead of bypassing the lock (AttachThreadInput tricks would let
        // the agent steal the keyboard from the person typing).
        guard let nowForeground = foregroundWindow(), handleValue(nowForeground.handle) == handleValue(window.handle) else {
            throw LumiereError.system(operation: "activateApplication.denied", code: lastWin32Error())
        }
    }

    public func runningApplications() async throws -> [AppRef] {
        var seen: Set<Int32> = []
        var apps: [AppRef] = []
        for window in collectWindows() where window.isVisible && window.pid > 0 {
            if seen.insert(window.pid).inserted {
                apps.append(window.appRef)
            }
        }
        return apps
    }

    /// Only exact whole Office application names are aliases. Text such as
    /// "o Excel de vendas" is not a request for the program itself.
    private static let officeApplications: [String: (String, [String])] = [
        "winword": ("Word", ["Microsoft Word"]),
        "excel": ("Excel", ["Microsoft Excel"]),
        "powerpnt": ("PowerPoint", ["Microsoft PowerPoint"]),
        "onenote": ("OneNote", ["Microsoft OneNote"]),
    ]

    static func officeStem(for name: String) -> String? {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return officeApplications.first { entry in
            ([entry.value.0] + entry.value.1).contains { $0.lowercased() == key }
        }?.key
    }

    /// Do not turn a document shortcut or a guessed path into an Office launch.
    /// Two different installations are ambiguous; never select one by iteration order.
    static func officeExecutable(stem: String, in catalog: [String: ResolvedApplication]) -> ResolvedApplication? {
        guard let office = officeApplications[stem] else { return nil }
        var result: ResolvedApplication?
        for item in catalog.values where !item.isShortcut && item.path.lowercased().hasSuffix(".exe")
            && executableStem(ofPath: item.path).lowercased() == stem {
            if let existing = result, applicationIdentity(ofPath: existing.path) != applicationIdentity(ofPath: item.path) {
                return nil
            }
            result = ResolvedApplication(path: item.path, displayName: office.0, isShortcut: false)
        }
        return result
    }

    /// exe-stem -> (displayName, alternateNames) for known Windows apps.
    private static let knownApplications: [String: (String, [String])] = [
        "notepad": ("Notepad", ["Bloco de Notas"]),
        "calc": ("Calculator", ["Calculadora"]),
        "calculator": ("Calculator", ["Calculadora"]),
        "mspaint": ("Paint", ["Microsoft Paint"]),
        "paint": ("Paint", []),
        "explorer": ("File Explorer", ["Explorer", "Explorador de Ficheiros", "Explorador de Arquivos"]),
        "cmd": ("Command Prompt", ["Linha de Comandos", "Prompt de Comando"]),
        "powershell": ("Windows PowerShell", ["PowerShell"]),
        "pwsh": ("PowerShell", []),
        "regedit": ("Registry Editor", ["Editor de Registo", "Editor do Registro"]),
        "taskmgr": ("Task Manager", ["Gestor de Tarefas", "Gerenciador de Tarefas"]),
        "msedge": ("Microsoft Edge", ["Edge"]),
        "chrome": ("Google Chrome", ["Chrome"]),
        "firefox": ("Mozilla Firefox", ["Firefox"]),
        "brave": ("Brave", ["Brave Browser"]),
        "opera": ("Opera", ["Navegador Opera", "Opera Browser", "Browser Opera"]),
        "vivaldi": ("Vivaldi", []),
        "arc": ("Arc", []),
    ]

    /// Deduplicated installed apps for `InstalledAppsCatalog` and
    /// `FastPathEngine`: every catalog entry becomes an `InstalledApp`,
    /// with well-known Windows apps getting canonical display names and
    /// localized alternate names.
    public func installedApplications() -> [InstalledApp] {
        Self.installedApplications(in: catalog())
    }

    static func installedApplications(in catalog: [String: ResolvedApplication]) -> [InstalledApp] {
        var byPath: [String: InstalledApp] = [:]
        // Prefer a friendly shortcut label over the raw filename; choose one
        // deterministically when several shortcuts point to the same executable.
        let ordered = catalog.values.sorted { a, b in
            let aRaw = a.displayName.caseInsensitiveCompare(executableStem(ofPath: a.path)) == .orderedSame
            let bRaw = b.displayName.caseInsensitiveCompare(executableStem(ofPath: b.path)) == .orderedSame
            if aRaw != bRaw { return !aRaw }
            return (a.displayName, a.path) < (b.displayName, b.path)
        }
        for resolved in ordered {
            let path = resolved.path
            let lowered = path.lowercased()
            guard lowered.hasSuffix(".exe") || lowered.hasSuffix(".lnk") else { continue }
            let stem = executableStem(ofPath: path).lowercased()
            if let claimed = officeStem(for: resolved.displayName) ?? officeStem(for: stem),
               resolved.isShortcut || !lowered.hasSuffix(".exe") || stem != claimed {
                // A shortcut to a document or to another program cannot supply
                // one of the reserved Office application names to the router.
                continue
            }
            let office = !resolved.isShortcut && lowered.hasSuffix(".exe") ? officeApplications[stem] : nil
            let entry = office ?? knownApplications[stem]
            let displayName = entry?.0 ?? resolved.displayName
            // The exe file name itself ("calc.exe") is an alternate name so
            // spoken aliases that resolve to exe names still match.
            var alternates = Set(entry?.1 ?? [])
            if resolved.displayName != displayName { alternates.insert(resolved.displayName) }
            alternates.insert((path as NSString).lastPathComponent)
            let identity = applicationIdentity(ofPath: path)
            if var existing = byPath[identity] {
                var merged = Set(existing.alternateNames)
                merged.formUnion(alternates)
                if existing.displayName != displayName { merged.insert(displayName) }
                if let preferred = entry?.0, preferred != existing.displayName {
                    merged.insert(existing.displayName)
                    existing.displayName = preferred
                }
                existing.alternateNames = merged.sorted()
                byPath[identity] = existing
            } else {
                byPath[identity] = InstalledApp(
                    displayName: displayName, bundleID: identity, path: path, alternateNames: alternates.sorted()
                )
            }
        }
        return byPath.values.sorted {
            let comparison = $0.displayName.localizedCaseInsensitiveCompare($1.displayName)
            return comparison == .orderedSame ? $0.bundleID < $1.bundleID : comparison == .orderedAscending
        }
    }

    // MARK: - Name validation

    /// A plain application name: no quotes, path separators, shell
    /// metacharacters or control characters. Interior spaces are allowed
    /// only when the whole string later matches a catalogue entry exactly
    /// (display names like "Visual Studio Code" do contain spaces).
    static func isPlainApplicationName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 256 else { return false }
        let forbidden: Set<Character> = ["\"", "/", "\\", "&", "|", "^", "%", "<", ">", ";", "`", "\n", "\r", "\0"]
        return !trimmed.contains(where: { forbidden.contains($0) })
            && !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
    }

    // MARK: - Catalog

    private func catalog() -> [String: ResolvedApplication] {
        lock.withLock {
            if let cachedCatalog { return cachedCatalog }
            var catalog: [String: ResolvedApplication] = [:]
            // Built-in system apps first: their %WINDIR% paths are more
            // reliable than whatever a Start Menu shortcut resolves to.
            for (key, resolved) in Self.systemAppsCatalog() where catalog[key] == nil {
                catalog[key] = resolved
            }
            for (key, path) in Self.appPathsCatalog() where catalog[key] == nil {
                catalog[key] = ResolvedApplication(path: path, displayName: executableStem(ofPath: path), isShortcut: false)
            }
            for (key, path) in Self.startMenuCatalog() where catalog[key] == nil {
                // The program itself when the shortcut only points at it, so that what is opened and what is running have
                // the same identity. An installer's "advertised" shortcut points at an icon.
                let target = nativeString(lumiere_win_shortcut_target(path)).flatMap { target -> String? in
                    let lowered = target.lowercased()
                    return lowered.hasSuffix(".exe") && !lowered.contains("\\windows\\installer\\")
                        && FileManager.default.fileExists(atPath: target) ? target : nil
                }
                catalog[key] = ResolvedApplication(
                    path: target ?? path, displayName: executableStem(ofPath: path), isShortcut: target == nil)
            }
            cachedCatalog = catalog
            return catalog
        }
    }

    /// Registry `App Paths`: subkey named `<exe>.exe`, default value is the
    /// full path. Keys are the lowercased exe file names.
    private static func appPathsCatalog() -> [String: String] {
        var catalog: [String: String] = [:]
        let roots: [HKEY] = [HKEY_LOCAL_MACHINE, HKEY_CURRENT_USER]
        var subkeyPath = wideString("SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\App Paths")
        for root in roots {
            var key: HKEY!
            guard RegOpenKeyExW(root, &subkeyPath, 0, DWORD(0x20019), &key) == 0, let key else { continue }
            defer { _ = RegCloseKey(key) }
            var index: DWORD = 0
            while true {
                var nameBuffer = [WCHAR](repeating: 0, count: 256)
                var nameSize = DWORD(nameBuffer.count)
                let rc = RegEnumKeyExW(key, index, &nameBuffer, &nameSize, nil, nil, nil, nil)
                if rc != 0 { break }
                let exeName = String(decoding: nameBuffer[..<Int(nameSize)], as: UTF16.self)
                if let path = appPathValue(key: key, exeName: exeName) {
                    let lowered = exeName.lowercased()
                    // Some App Paths defaults are quoted (e.g. VS products);
                    // strip one surrounding quote pair so launches do not
                    // double-quote the path.
                    let unquoted = path.hasPrefix("\"") && path.hasSuffix("\"") && path.count >= 2
                        ? String(path.dropFirst().dropLast())
                        : path
                    if catalog[lowered] == nil {
                        catalog[lowered] = unquoted
                    }
                }
                index += 1
            }
        }
        return catalog
    }

    private static func appPathValue(key: HKEY, exeName: String) -> String? {
        var subkeyName = wideString(exeName)
        var subkey: HKEY!
        guard RegOpenKeyExW(key, &subkeyName, 0, DWORD(0x20019), &subkey) == 0, let subkey else { return nil }
        defer { _ = RegCloseKey(subkey) }
        var buffer = [UInt8](repeating: 0, count: 4096)
        var byteCount = DWORD(buffer.count)
        var valueType: DWORD = 0
        let rc = buffer.withUnsafeMutableBufferPointer { bytes in
            RegQueryValueExW(subkey, nil, nil, &valueType, bytes.baseAddress, &byteCount)
        }
        guard rc == 0, valueType == 1 || valueType == 2, byteCount >= 2 else { return nil }
        let units = buffer[..<Int(byteCount)].withUnsafeBytes { raw -> [WCHAR] in
            let pointer = raw.bindMemory(to: WCHAR.self)
            return Array(pointer.prefix(Int(byteCount) / MemoryLayout<WCHAR>.size))
        }
        var wide = units
        if wide.last == 0 { wide.removeLast() }
        if valueType == 2 {
            // REG_EXPAND_SZ: expand %VAR% references.
            var expanded = [WCHAR](repeating: 0, count: 4096)
            let expandedCount = expanded.count
            let copied = wide.withUnsafeBufferPointer { source in
                expanded.withUnsafeMutableBufferPointer { target in
                    ExpandEnvironmentStringsW(source.baseAddress, target.baseAddress, DWORD(expandedCount))
                }
            }
            if copied > 0 {
                wide = Array(expanded[..<Int(copied)])
                if wide.last == 0 { wide.removeLast() }
            }
        }
        let path = String(decoding: wide, as: UTF16.self)
        return path.isEmpty ? nil : path
    }

    /// Start Menu shortcuts: file stem (lowercased) -> .lnk path, recursive.
    private static func startMenuCatalog() -> [String: String] {
        var catalog: [String: String] = [:]
        let roots = [
            (ProcessInfo.processInfo.environment["ProgramData"] ?? "C:\\ProgramData") + "\\Microsoft\\Windows\\Start Menu\\Programs",
            (ProcessInfo.processInfo.environment["APPDATA"] ?? "") + "\\Microsoft\\Windows\\Start Menu\\Programs",
        ]
        for root in roots where !root.hasPrefix("\\") {
            guard let enumerator = FileManager.default.enumerator(atPath: root) else { continue }
            for case let file as String in enumerator {
                guard (file as NSString).pathExtension.lowercased() == "lnk" else { continue }
                let stem = (file as NSString).deletingPathExtension
                let name = (stem as NSString).lastPathComponent.lowercased()
                let fullPath = (root as NSString).appendingPathComponent(file)
                if catalog[name] == nil {
                    catalog[name] = fullPath
                }
            }
        }
        return catalog
    }

    /// Built-in Windows system applications resolved from
    /// `%WINDIR%\System32` when the executable exists. Catalog keys cover
    /// the localized alias names so `open(application: "bloco de notas")`
    /// resolves like "notepad".
    private static func systemAppsCatalog() -> [String: ResolvedApplication] {
        let windir = ProcessInfo.processInfo.environment["WINDIR"] ?? "C:\\Windows"
        let system32 = windir + "\\System32"
        struct Entry {
            var aliases: [String]
            var displayName: String
            /// Candidate paths relative to System32 or the Windows folder, first existing wins.
            var candidates: [String]
        }
        let entries: [Entry] = [
            Entry(aliases: ["notepad", "notepad.exe", "bloco de notas"], displayName: "Notepad", candidates: ["notepad.exe"]),
            Entry(aliases: ["calc", "calc.exe", "calculator", "calculadora"], displayName: "Calculator", candidates: ["calc.exe"]),
            Entry(aliases: ["mspaint", "mspaint.exe", "paint"], displayName: "Paint", candidates: ["mspaint.exe"]),
            Entry(aliases: ["explorer", "explorer.exe"], displayName: "File Explorer", candidates: ["explorer.exe"]),
            Entry(aliases: ["cmd", "cmd.exe"], displayName: "Command Prompt", candidates: ["cmd.exe"]),
            Entry(aliases: ["powershell", "powershell.exe"], displayName: "Windows PowerShell",
                  candidates: ["WindowsPowerShell\\v1.0\\powershell.exe", "powershell.exe"]),
            Entry(aliases: ["regedit", "regedit.exe"], displayName: "Registry Editor", candidates: ["regedit.exe"]),
            Entry(aliases: ["taskmgr", "taskmgr.exe"], displayName: "Task Manager", candidates: ["taskmgr.exe"]),
        ]
        var catalog: [String: ResolvedApplication] = [:]
        for entry in entries {
            guard let path = entry.candidates
                .flatMap({ [system32 + "\\" + $0, windir + "\\" + $0] })
                .first(where: { FileManager.default.fileExists(atPath: $0) }) else { continue }
            let resolved = ResolvedApplication(path: path, displayName: entry.displayName, isShortcut: false)
            for alias in entry.aliases {
                let key = alias.lowercased()
                if catalog[key] == nil { catalog[key] = resolved }
            }
        }
        return catalog
    }

    // MARK: - Launching

    private func launchExecutable(_ path: String) throws -> Int32 {
        try hostPolicy.authorize(pointer: false)
        var commandLine = wideString("\"\(path)\"")
        var startupInfo = STARTUPINFOW()
        startupInfo.cb = DWORD(MemoryLayout<STARTUPINFOW>.size)
        var processInfo = PROCESS_INFORMATION()
        // CREATE_NEW_CONSOLE (0x10): console apps like PowerShell must not
        // inherit (and compete for input with) the agent's own console.
        let created = commandLine.withUnsafeMutableBufferPointer { buffer in
            CreateProcessW(nil, buffer.baseAddress, nil, nil, false, 0x10, nil, nil, &startupInfo, &processInfo)
        }
        guard created else {
            throw LumiereError.system(operation: "openApplication", code: lastWin32Error())
        }
        let pid = Int32(processInfo.dwProcessId)
        if let thread = processInfo.hThread { _ = CloseHandle(thread) }
        if let process = processInfo.hProcess { _ = CloseHandle(process) }
        return pid
    }

    private func shellExecute(_ file: String) throws {
        try hostPolicy.authorize(pointer: false)
        var fileWide = wideString(file)
        let result = fileWide.withUnsafeMutableBufferPointer { buffer in
            ShellExecuteW(nil, nil, buffer.baseAddress, nil, nil, Int32(SW_SHOWNORMAL))
        }
        guard let result, Int(bitPattern: UnsafeRawPointer(result)) > 32 else {
            throw LumiereError.system(operation: "shellExecute", code: lastWin32Error())
        }
    }


}


/// The shared application catalog remains shared. Only the new typed
/// one-shot route carries an exact per-session execution lease; generic
/// application/URL behavior is unchanged by this narrowly scoped wrapper.
struct WindowsKnownFolderSessionController: KnownFolderApplicationController, ForegroundVerifiedApplicationController, Sendable {
    let base: WindowsApplicationController
    let input: WindowsInputDriver

    func open(knownFolder: KnownSystemFolder) async -> KnownFolderOpenResult {
        guard knownFolder != .applications else { return .unsupported }
        let lease: WindowsInputActionLease
        do { lease = try input.borrowKnownFolderLease() } catch { return .notSent }
        return await base.open(knownFolder: knownFolder, lease: lease)
    }

    func openAndVerify(application: String) async throws -> (app: AppRef, window: WindowCaptureIdentity) {
        try await base.openAndVerify(application: application)
    }
    func open(application: String) async throws -> AppRef { try await base.open(application: application) }
    func open(url: URL) async throws { try await base.open(url: url) }
    func open(url: URL, with application: AppRef) async throws { try await base.open(url: url, with: application) }
    func activate(_ app: AppRef) async throws { try await base.activate(app) }
    func runningApplications() async throws -> [AppRef] { try await base.runningApplications() }
}
