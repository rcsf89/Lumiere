import Foundation
import LumiereCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if os(Windows)
import WinSDK
#endif

// MARK: - Schedule Configuration (Explicit Opt-In)

/// Explicit opt-in update check schedule.
/// Aligned with `docs/lumiere/qa-recuperacao-atualizacao.md`:
/// - Auto-check is OFF by default.
/// - Never forces auto-start (HKCU Run or scheduled tasks).
/// - Never requests silent UAC elevation.
/// - Launching after install remains optional and off by default.
public struct WindowsUpdateScheduleConfiguration: Codable, Equatable, Sendable {
    public static let minimumIntervalSeconds: TimeInterval = 60 * 60
    public static let defaultIntervalSeconds: TimeInterval = 24 * 60 * 60

    public var enabled: Bool
    public var checkIntervalSeconds: TimeInterval
    public var allowMeteredNetwork: Bool
    public var launchAfterInstall: Bool
    public var allowSilentElevation: Bool
    public var registersAutoStart: Bool

    public static let disabled = WindowsUpdateScheduleConfiguration(enabled: false)

    public init(
        enabled: Bool = false,
        checkIntervalSeconds: TimeInterval = defaultIntervalSeconds,
        allowMeteredNetwork: Bool = false,
        launchAfterInstall: Bool = false,
        allowSilentElevation: Bool = false,
        registersAutoStart: Bool = false
    ) {
        self.enabled = enabled
        self.checkIntervalSeconds = max(Self.minimumIntervalSeconds, checkIntervalSeconds)
        self.allowMeteredNetwork = allowMeteredNetwork
        self.launchAfterInstall = launchAfterInstall
        self.allowSilentElevation = allowSilentElevation
        self.registersAutoStart = registersAutoStart
    }

    public func isCheckDue(lastCheck: Date?, now: Date) -> Bool {
        guard enabled else { return false }
        guard let lastCheck, lastCheck <= now else { return true }
        let interval = max(Self.minimumIntervalSeconds, checkIntervalSeconds)
        return now.timeIntervalSince(lastCheck) >= interval
    }
}

// MARK: - Path Safety & Reparse Point Inspection

public struct WindowsPathAttributes: Equatable, Sendable {
    public let exists: Bool
    public let isDirectory: Bool
    public let isReparsePoint: Bool

    public init(exists: Bool, isDirectory: Bool, isReparsePoint: Bool) {
        self.exists = exists
        self.isDirectory = isDirectory
        self.isReparsePoint = isReparsePoint
    }
}

/// Abstracts file-system attribute inspection so unit tests can simulate junctions,
/// symlinks, and reparse points without requiring Windows developer/admin privileges.
public protocol WindowsPathInspecting: Sendable {
    func attributes(at path: String) -> WindowsPathAttributes
}

/// Real Windows path inspector using `GetFileAttributesW` (`FILE_ATTRIBUTE_REPARSE_POINT`).
public struct SystemWindowsPathInspector: WindowsPathInspecting {
    public init() {}

    public func attributes(at path: String) -> WindowsPathAttributes {
        #if os(Windows)
        let wide = wideString(path)
        let attrs = wide.withUnsafeBufferPointer { buffer in
            GetFileAttributesW(buffer.baseAddress)
        }
        guard attrs != DWORD(bitPattern: -1) else {
            return WindowsPathAttributes(exists: false, isDirectory: false, isReparsePoint: false)
        }
        let isDir = (attrs & DWORD(FILE_ATTRIBUTE_DIRECTORY)) != 0
        let isReparse = (attrs & DWORD(FILE_ATTRIBUTE_REPARSE_POINT)) != 0
        return WindowsPathAttributes(exists: true, isDirectory: isDir, isReparsePoint: isReparse)
        #else
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDir)
        guard exists else {
            return WindowsPathAttributes(exists: false, isDirectory: false, isReparsePoint: false)
        }
        let url = URL(fileURLWithPath: path)
        let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey])
        return WindowsPathAttributes(
            exists: true,
            isDirectory: isDir.boolValue,
            isReparsePoint: values?.isSymbolicLink == true
        )
        #endif
    }
}

// MARK: - Authenticode Verification Hook (Fail-Closed Default)

public struct WindowsAuthenticodeEvidence: Equatable, Sendable {
    public let isSigned: Bool
    public let isChainTrusted: Bool
    public let hasValidTimestamp: Bool
    public let publisherName: String?
    public let certificateThumbprintSHA256: String?

    public init(
        isSigned: Bool,
        isChainTrusted: Bool,
        hasValidTimestamp: Bool,
        publisherName: String?,
        certificateThumbprintSHA256: String?
    ) {
        self.isSigned = isSigned
        self.isChainTrusted = isChainTrusted
        self.hasValidTimestamp = hasValidTimestamp
        self.publisherName = publisherName
        self.certificateThumbprintSHA256 = certificateThumbprintSHA256
    }
}

/// Protocol-injectable Authenticode verification boundary.
public protocol WindowsAuthenticodeVerifying: Sendable {
    /// False until platform verification is deliberately configured. Local QA remains available.
    var canVerifyDownloadedUpdates: Bool { get }
    func verify(fileAt url: URL) throws -> WindowsAuthenticodeEvidence
}

extension WindowsAuthenticodeVerifying {
    public var canVerifyDownloadedUpdates: Bool { false }
}

/// Fail-closed default verifier: refuses every package until a real platform WinVerifyTrust
/// verifier is wired and confirms signature, chain, timestamp, publisher, and thumbprint.
public struct FailClosedAuthenticodeVerifier: WindowsAuthenticodeVerifying {
    public init() {}

    public func verify(fileAt url: URL) throws -> WindowsAuthenticodeEvidence {
        throw WindowsUpdateEngineError.authenticodeVerificationUnavailable
    }
}

// MARK: - Payload Downloader Hook

public protocol WindowsUpdateDownloading: Sendable {
    func download(from url: URL, to destination: URL, maxBytes: Int64, policy: WindowsUpdatePolicy) async throws
}

/// Ephemeral `URLSession` downloader (no cookies, no cache, no credentials) that enforces
/// `WindowsUpdatePolicy` on the initial request and every HTTP redirect.
public struct URLSessionWindowsUpdateDownloader: WindowsUpdateDownloading {
    public init() {}

    public func download(
        from url: URL,
        to destination: URL,
        maxBytes: Int64,
        policy: WindowsUpdatePolicy
    ) async throws {
        try policy.allowsURL(url)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 30
        configuration.httpAdditionalHeaders = [
            "User-Agent": "Lumiere-Windows-Updater",
            "Accept-Language": "pt-PT, en;q=0.5",
        ]

        let delegate = try DownloadReceiver(
            originalURL: url,
            destination: destination,
            maxBytes: maxBytes,
            policy: policy
        )
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        let task = session.dataTask(with: request)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                delegate.start(task: task, continuation: continuation)
            }
        } onCancel: {
            task.cancel()
        }
    }
}

private final class DownloadReceiver: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let originalURL: URL
    private let maxBytes: Int64
    private let policy: WindowsUpdatePolicy
    private let fileHandle: FileHandle
    private var receivedBytes: Int64 = 0
    private var failure: (any Error)?
    private var continuation: CheckedContinuation<Void, any Error>?

    init(originalURL: URL, destination: URL, maxBytes: Int64, policy: WindowsUpdatePolicy) throws {
        self.originalURL = originalURL
        self.maxBytes = maxBytes
        self.policy = policy
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw WindowsUpdateEngineError.stagingFailed("Não foi possível criar o ficheiro temporário de transferência.")
        }
        self.fileHandle = try FileHandle(forWritingTo: destination)
        super.init()
    }

    func start(task: URLSessionTask, continuation: CheckedContinuation<Void, any Error>) {
        lock.lock()
        self.continuation = continuation
        lock.unlock()
        task.resume()
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let target = request.url else {
            recordFailure(WindowsUpdateValidationError.untrustedHost(""))
            completionHandler(nil)
            task.cancel()
            return
        }
        do {
            try policy.validateRedirect(from: originalURL, to: target)
            if let current = task.currentRequest?.url {
                try policy.validateRedirect(from: current, to: target)
            }
            completionHandler(request)
        } catch {
            recordFailure(error)
            completionHandler(nil)
            task.cancel()
        }
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            recordFailure(WindowsUpdateEngineError.httpStatusRejected(http.statusCode))
            completionHandler(.cancel)
            return
        }
        if response.expectedContentLength > maxBytes {
            recordFailure(WindowsUpdateValidationError.invalidPayloadSize(response.expectedContentLength))
            completionHandler(.cancel)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        guard failure == nil else {
            lock.unlock()
            return
        }
        receivedBytes += Int64(data.count)
        let exceeded = receivedBytes > maxBytes
        let total = receivedBytes
        lock.unlock()

        if exceeded {
            recordFailure(WindowsUpdateValidationError.invalidPayloadSize(total))
            dataTask.cancel()
            return
        }
        do {
            try fileHandle.write(contentsOf: data)
        } catch {
            recordFailure(error)
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        try? fileHandle.close()
        lock.lock()
        let finalError = failure ?? error
        let cont = continuation
        continuation = nil
        lock.unlock()

        if let finalError {
            cont?.resume(throwing: finalError)
        } else {
            cont?.resume()
        }
    }

    private func recordFailure(_ error: any Error) {
        lock.lock()
        if failure == nil { failure = error }
        lock.unlock()
    }
}

// MARK: - Recovery Checkpoint Metadata

/// Persisted recovery checkpoint written only after payload SHA-256 and Authenticode checks pass.
/// Tracks user data and Windows Credential Manager isolation so rollback never touches
/// third-party files, user settings, credentials, or startup entries.
public struct WindowsUpdateCheckpoint: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1
    public static let defaultCredentialPrefix = "dev.lumiere.secrets/"

    public let schemaVersion: Int
    public let checkpointID: String
    public let createdAtISO8601: String
    public let currentVersion: LumiereSemVer
    public let targetVersion: LumiereSemVer
    public let architecture: WindowsArchitecture
    public let channel: WindowsUpdateChannel
    public let installDirectory: String
    public let stagingDirectory: String
    public let stagedPayloadPath: String
    public let stagedPayloadSHA256: String
    public let stagedPayloadBytes: Int64
    public let preservedUserDataPaths: [String]
    public let preservedCredentialPrefix: String
    public let touchesAutoStart: Bool
    public let touchesThirdPartyData: Bool
    public let rollbackInstructions: [String]

    public static func defaultRollbackInstructions(
        currentVersion: LumiereSemVer,
        targetVersion: LumiereSemVer,
        credentialPrefix: String
    ) -> [String] {
        [
            "Fechar qualquer instância em execução do Lumière antes de iniciar recuperação ou reversão.",
            "Não apagar dados de utilizador nem credenciais no Windows Credential Manager com prefixo '\(credentialPrefix)'.",
            "Não modificar entradas de arranque automático (HKCU Run) nem pastas de terceiros.",
            "Para reverter de \(targetVersion) para \(currentVersion), desinstalar apenas o candidato instalado ou restaurar o checkpoint de VM S1 validado.",
        ]
    }
}

// MARK: - Engine Errors

public enum WindowsUpdateEngineError: Error, Equatable, Sendable {
    case silentElevationForbidden
    case autoStartForbidden
    case invalidStagingFolderName(String)
    case unsafePath(String)
    case reparsePointDetected(String)
    case stagingDestinationAlreadyExists(String)
    case stagingParentMissingOrNotDirectory(String)
    case userDataIsolationViolation(String)
    case payloadSourceUnavailable
    case releaseManifestNotAuthenticated
    case remoteConsentRequired
    case payloadSizeMismatch(expected: Int64, actual: Int64)
    case payloadDigestMismatch(expected: String, actual: String)
    case authenticodeVerificationUnavailable
    case unsignedPayload
    case untrustedSignatureChain
    case missingAuthenticodeTimestamp
    case authenticodePublisherMismatch(expected: String, actual: String?)
    case authenticodeThumbprintMismatch(expected: String, actual: String?)
    case httpStatusRejected(Int)
    case stagingFailed(String)
}

/// Local trust boundary for detached release signatures. A verifier must bind
/// the exact bytes to the configured release publisher, independently of any
/// identity declared inside the manifest. No production verifier is bundled.
public protocol WindowsReleaseManifestVerifying: Sendable {
    func authenticates(_ manifest: Data, detachedSignature: Data) -> Bool
}

// MARK: - Windows Update Engine

/// Orchestrates manifest validation, safe staging, SHA-256 verification, fail-closed Authenticode
/// verification, and isolated recovery checkpoint generation for Windows updates.
public actor WindowsUpdateEngine {
    public enum PayloadSource: Sendable {
        case remote(approval: Foundation.UUID)
        case localFile(URL)
    }

    public enum State: Equatable, Sendable {
        case idle
        case manifestValidated(LumiereSemVer)
        case stagedAndVerified(WindowsUpdateCheckpoint)
        case blocked(String)
    }

    public let currentVersion: LumiereSemVer
    public let currentArchitecture: WindowsArchitecture
    public let currentWindowsVersion: WindowsOSVersion
    public let policy: WindowsUpdatePolicy

    public private(set) var schedule: WindowsUpdateScheduleConfiguration
    public private(set) var lastCheck: Date?
    public private(set) var state: State = .idle

    // The QA application has no authenticated release channel or production verifier.
    // Settings must report absence, not "up to date": no network check took place.
    static var unconfiguredChannelStatus: String { InterfaceText.localized("Atualizações: canal assinado não configurado. Não foi feita qualquer consulta.") }

    typealias Notice = WindowsUpdateNoticePolicy<WindowsUpdateManifest>
    private var presentation = Notice()
    private var releaseAuthenticated = false
    private let releaseVerifier: (any WindowsReleaseManifestVerifying)?
    private var displayedManifest: WindowsUpdateManifest?
    struct DownloadApproval: Sendable {
        let id: Foundation.UUID
        let manifest: WindowsUpdateManifest
        let expires: ContinuousClock.Instant
        init(manifest: WindowsUpdateManifest, issuedAt: ContinuousClock.Instant) {
            self.id = Foundation.UUID()
            self.manifest = manifest
            self.expires = issuedAt.advanced(by: .seconds(300))
        }
        func matches(_ token: Foundation.UUID, candidate: WindowsUpdateManifest, at now: ContinuousClock.Instant) -> Bool {
            token == id && candidate == manifest && now < expires
        }
    }
    private var approval: DownloadApproval?
    private var approvalReview: Notice.Review?

    private let pathInspector: any WindowsPathInspecting
    private let authenticodeVerifier: any WindowsAuthenticodeVerifying
    private let downloader: (any WindowsUpdateDownloading)?

    public init(
        currentVersion: LumiereSemVer,
        currentArchitecture: WindowsArchitecture = .current,
        currentWindowsVersion: WindowsOSVersion,
        policy: WindowsUpdatePolicy,
        schedule: WindowsUpdateScheduleConfiguration = .disabled,
        pathInspector: any WindowsPathInspecting = SystemWindowsPathInspector(),
        authenticodeVerifier: any WindowsAuthenticodeVerifying = FailClosedAuthenticodeVerifier(),
        releaseVerifier: (any WindowsReleaseManifestVerifying)? = nil,
        downloader: (any WindowsUpdateDownloading)? = URLSessionWindowsUpdateDownloader()
    ) {
        self.currentVersion = currentVersion
        self.currentArchitecture = currentArchitecture
        self.currentWindowsVersion = currentWindowsVersion
        self.policy = policy
        // Enforce non-elevation and no auto-start invariants at initialization.
        var safeSchedule = schedule
        safeSchedule.allowSilentElevation = false
        safeSchedule.registersAutoStart = false
        self.schedule = safeSchedule
        self.pathInspector = pathInspector
        self.authenticodeVerifier = authenticodeVerifier
        self.releaseVerifier = releaseVerifier
        self.downloader = downloader
    }

    /// Updates opt-in schedule while strictly refusing silent elevation or auto-start registration.
    public func setSchedule(_ configuration: WindowsUpdateScheduleConfiguration) throws {
        guard !configuration.allowSilentElevation else {
            throw WindowsUpdateEngineError.silentElevationForbidden
        }
        guard !configuration.registersAutoStart else {
            throw WindowsUpdateEngineError.autoStartForbidden
        }
        revokeDownloadApproval()
        self.schedule = configuration
    }

    public func isCheckDue(at now: Date = Date()) -> Bool {
        schedule.isCheckDue(lastCheck: lastCheck, now: now)
    }

    /// Parses and validates an update manifest without touching disk or launching any installer.
    public func evaluateManifest(
        _ data: Data, detachedSignature: Data? = nil, at now: Date = Date()
    ) throws -> WindowsUpdateManifest {
        // An identical accepted refresh still revokes a one-shot approval, but
        // does not undo "Later". A rejected refresh withdraws the old notice.
        approval = nil
        let manifest: WindowsUpdateManifest
        do {
            manifest = try WindowsUpdateManifest.parse(data)
            releaseAuthenticated = false
            if let signature = detachedSignature {
                guard !signature.isEmpty, signature.count <= WindowsUpdateManifest.maxManifestBytes,
                      releaseVerifier?.authenticates(data, detachedSignature: signature) == true else {
                    throw WindowsUpdateEngineError.releaseManifestNotAuthenticated
                }
                releaseAuthenticated = true
            }
            try policy.validate(
                manifest: manifest,
                currentVersion: currentVersion,
                currentArchitecture: currentArchitecture,
                currentWindowsVersion: currentWindowsVersion
            )
        } catch {
            revokeDownloadApproval()
            throw error
        }
        // Never invite a review when a downloaded installer could not be verified.
        let reviewable = releaseAuthenticated && authenticodeVerifier.canVerifyDownloadedUpdates && downloader != nil
        presentation.evaluated(reviewable ? manifest : nil)
        lastCheck = now
        displayedManifest = manifest
        state = .manifestValidated(manifest.version)
        return manifest
    }

    private func observeNoticeActivity(_ activity: Notice.Activity?) {
        presentation.activity = activity
        if activity?.isIdle != true {
            approval = nil
            approvalReview = nil
            presentation.interruptOpenDetails()
        }
    }

    /// Local presentation only. The caller supplies a fresh activity snapshot for
    /// each gesture. Reading, deferring or reviewing never mints a download token.
    func visibleNotice(while activity: Notice.Activity?) -> (WindowsUpdateManifest, Notice.Copy)? {
        observeNoticeActivity(activity)
        guard let candidate = displayedManifest, let copy = presentation.visibleNotice else { return nil }
        return (candidate, copy)
    }

    func deferNotice(for candidate: WindowsUpdateManifest, while activity: Notice.Activity?) {
        observeNoticeActivity(activity)
        guard displayedManifest == candidate, presentation.visibleNotice != nil else { return }
        approval = nil
        presentation.later(for: candidate)
    }

    func revisitNoticeFromSettings(for candidate: WindowsUpdateManifest, while activity: Notice.Activity?) {
        observeNoticeActivity(activity)
        presentation.revisitFromSettings(for: candidate)
    }

    func reviewNotice(for candidate: WindowsUpdateManifest, while activity: Notice.Activity?) -> Notice.Review? {
        observeNoticeActivity(activity)
        return presentation.reviewDetails(for: candidate)
    }

    func finishNoticeReview(_ review: Notice.Review, outcome: Notice.Outcome) {
        // A dismissed review cannot leave a live one-shot approval behind.
        // Conversely a late dismissal must not revoke a newer user's decision.
        if presentation.finish(review, outcome: outcome) { approval = nil }
    }

    /// Call only after a user confirms the displayed candidate; never from an automatic check.
    /// No network, disk write, startup registration or installation is performed here.
    public func confirmDownload(of manifest: WindowsUpdateManifest) throws -> Foundation.UUID {
        // Compatibility entry point: knowledge of the manifest alone never authorises I/O.
        try requireTrustedDisplay(manifest)
        throw WindowsUpdateEngineError.remoteConsentRequired
    }

    private func requireTrustedDisplay(_ manifest: WindowsUpdateManifest) throws {
        guard displayedManifest == manifest else {
            throw WindowsUpdateEngineError.remoteConsentRequired
        }
        guard authenticodeVerifier.canVerifyDownloadedUpdates else {
            throw WindowsUpdateEngineError.authenticodeVerificationUnavailable
        }
        guard releaseAuthenticated else {
            throw WindowsUpdateEngineError.releaseManifestNotAuthenticated
        }
    }

    func confirmDownload(of manifest: WindowsUpdateManifest, reviewing receipt: Notice.Review,
                         while activity: Notice.Activity?) throws -> Foundation.UUID {
        observeNoticeActivity(activity)
        try requireTrustedDisplay(manifest)
        guard activity?.isIdle == true, presentation.isCurrent(receipt), downloader != nil else {
            throw WindowsUpdateEngineError.remoteConsentRequired
        }
        let grant = DownloadApproval(manifest: manifest, issuedAt: .now)
        approvalReview = receipt
        approval = grant
        return grant.id
    }

    /// Closing the prompt, changing policy or refreshing the candidate invalidates unused approval.
    public func revokeDownloadApproval() {
        approval = nil
        approvalReview = nil
        displayedManifest = nil
        releaseAuthenticated = false
        presentation.evaluated(nil)
        if case .manifestValidated = state { state = .idle }
    }

    /// Stages the update payload into a brand-new, non-reparse directory, verifies its SHA-256 and
    /// Authenticode signature (fail-closed), and writes a recovery checkpoint preserving user data isolation.
    public func stageAndVerify(
        manifest: WindowsUpdateManifest,
        stagingParent: URL,
        stagingFolderName: String,
        installDirectory: URL,
        preservedUserDataPaths: [URL],
        credentialPrefix: String = WindowsUpdateCheckpoint.defaultCredentialPrefix,
        payloadSource: PayloadSource,
        now: Date = Date()
    ) async throws -> WindowsUpdateCheckpoint {
        try policy.validate(
            manifest: manifest,
            currentVersion: currentVersion,
            currentArchitecture: currentArchitecture,
            currentWindowsVersion: currentWindowsVersion
        )

        if case .remote(let id) = payloadSource {
            guard releaseAuthenticated, displayedManifest == manifest,
                  let receipt = approvalReview, presentation.isCurrent(receipt), presentation.activity?.isIdle == true,
                  let granted = approval, granted.matches(id, candidate: manifest, at: .now) else {
                throw WindowsUpdateEngineError.remoteConsentRequired
            }
            // Consume before the first suspension or filesystem operation, including on failure.
            revokeDownloadApproval()
            guard authenticodeVerifier.canVerifyDownloadedUpdates else {
                throw WindowsUpdateEngineError.authenticodeVerificationUnavailable
            }
            guard downloader != nil else { throw WindowsUpdateEngineError.payloadSourceUnavailable }
        }
        try Task.checkCancellation()
        guard Self.isSafeSingleSegmentName(stagingFolderName) else {
            throw WindowsUpdateEngineError.invalidStagingFolderName(stagingFolderName)
        }

        let parentPath = Self.normalizePath(stagingParent.path)
        let installPath = Self.normalizePath(installDirectory.path)
        let userDataPaths = preservedUserDataPaths.map { Self.normalizePath($0.path) }

        try validatePlainExistingDirectory(parentPath)
        try validatePathSyntaxAndAncestors(installPath)

        let stagingDirURL = stagingParent.appendingPathComponent(stagingFolderName, isDirectory: true)
        let stagingDirPath = Self.normalizePath(stagingDirURL.path)

        // Never reuse a pre-existing staging destination or traverse a reparse point.
        let destinationAttrs = pathInspector.attributes(at: stagingDirPath)
        if destinationAttrs.isReparsePoint {
            throw WindowsUpdateEngineError.reparsePointDetected(stagingDirPath)
        }
        if destinationAttrs.exists {
            throw WindowsUpdateEngineError.stagingDestinationAlreadyExists(stagingDirPath)
        }

        // Enforce strict separation between user data, install directory, and staging directory.
        try validateUserDataIsolation(
            stagingDir: stagingDirPath,
            installDir: installPath,
            preservedUserDataPaths: userDataPaths
        )

        let payloadFilename = Self.safePayloadFilename(from: manifest.downloadURL, version: manifest.version)
        let stagedPayloadURL = stagingDirURL.appendingPathComponent(payloadFilename, isDirectory: false)
        let checkpointURL = stagingDirURL.appendingPathComponent("checkpoint.json", isDirectory: false)

        // Atomic non-recursive directory creation: fails if destination raced into existence.
        do {
            try FileManager.default.createDirectory(at: stagingDirURL, withIntermediateDirectories: false)
        } catch {
            throw WindowsUpdateEngineError.stagingFailed("Não foi possível criar a pasta isolada de staging.")
        }

        var succeeded = false
        defer {
            if !succeeded {
                // Clean up ONLY the brand-new staging directory created in this run.
                try? FileManager.default.removeItem(at: stagingDirURL)
            }
        }

        // Re-check newly created directory to catch any reparse-point substitution.
        let createdAttrs = pathInspector.attributes(at: stagingDirPath)
        guard createdAttrs.exists, createdAttrs.isDirectory, !createdAttrs.isReparsePoint else {
            throw WindowsUpdateEngineError.reparsePointDetected(stagingDirPath)
        }

        switch payloadSource {
        case .remote:
            guard let downloader else {
                throw WindowsUpdateEngineError.payloadSourceUnavailable
            }
            try await downloader.download(
                from: manifest.downloadURL,
                to: stagedPayloadURL,
                maxBytes: manifest.payloadBytes,
                policy: policy
            )
        case .localFile(let sourceURL):
            let sourcePath = Self.normalizePath(sourceURL.path)
            try validatePlainExistingFile(sourcePath)
            try FileManager.default.copyItem(at: sourceURL, to: stagedPayloadURL)
        }

        try Task.checkCancellation()
        let stagedPayloadPath = Self.normalizePath(stagedPayloadURL.path)
        try validatePlainExistingFile(stagedPayloadPath)

        // 1. Streaming SHA-256 & exact byte count verification.
        let (actualSHA256, actualBytes) = try PureSwiftSHA256.hash(
            fileAt: stagedPayloadURL,
            maxBytes: manifest.payloadBytes
        )
        guard actualBytes == manifest.payloadBytes else {
            throw WindowsUpdateEngineError.payloadSizeMismatch(
                expected: manifest.payloadBytes,
                actual: actualBytes
            )
        }
        guard actualSHA256 == manifest.sha256.lowercased() else {
            throw WindowsUpdateEngineError.payloadDigestMismatch(
                expected: manifest.sha256.lowercased(),
                actual: actualSHA256
            )
        }

        // 2. Fail-closed Authenticode verification before accepting the staged candidate.
        let evidence: WindowsAuthenticodeEvidence
        do {
            evidence = try authenticodeVerifier.verify(fileAt: stagedPayloadURL)
        } catch {
            state = .blocked("Verificação Authenticode indisponível ou recusada.")
            throw error
        }
        try verifyAuthenticodeEvidence(evidence, against: manifest.authenticode)

        // 3. Persist recovery checkpoint metadata preserving user data & credentials isolation.
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let checkpoint = WindowsUpdateCheckpoint(
            schemaVersion: WindowsUpdateCheckpoint.currentSchemaVersion,
            checkpointID: Foundation.UUID().uuidString.lowercased(),
            createdAtISO8601: formatter.string(from: now),
            currentVersion: currentVersion,
            targetVersion: manifest.version,
            architecture: manifest.architecture,
            channel: manifest.channel,
            installDirectory: installPath,
            stagingDirectory: stagingDirPath,
            stagedPayloadPath: stagedPayloadPath,
            stagedPayloadSHA256: actualSHA256,
            stagedPayloadBytes: actualBytes,
            preservedUserDataPaths: userDataPaths,
            preservedCredentialPrefix: credentialPrefix,
            touchesAutoStart: false,
            touchesThirdPartyData: false,
            rollbackInstructions: WindowsUpdateCheckpoint.defaultRollbackInstructions(
                currentVersion: currentVersion,
                targetVersion: manifest.version,
                credentialPrefix: credentialPrefix
            )
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let encoded = try encoder.encode(checkpoint)
        try Task.checkCancellation()
        try encoded.write(to: checkpointURL, options: .atomic)

        succeeded = true
        state = .stagedAndVerified(checkpoint)
        return checkpoint
    }

    // MARK: - Internal Validation Helpers

    private func verifyAuthenticodeEvidence(
        _ evidence: WindowsAuthenticodeEvidence,
        against requirement: AuthenticodeRequirement
    ) throws {
        guard evidence.isSigned else {
            state = .blocked("Candidato sem assinatura Authenticode.")
            throw WindowsUpdateEngineError.unsignedPayload
        }
        guard evidence.isChainTrusted else {
            state = .blocked("Cadeia de confiança Authenticode inválida ou não verificável.")
            throw WindowsUpdateEngineError.untrustedSignatureChain
        }
        if requirement.requireTimestamp && !evidence.hasValidTimestamp {
            state = .blocked("Assinatura Authenticode sem carimbo temporal válido.")
            throw WindowsUpdateEngineError.missingAuthenticodeTimestamp
        }
        guard evidence.publisherName == requirement.publisherName else {
            state = .blocked("Identidade de editor Authenticode divergente.")
            throw WindowsUpdateEngineError.authenticodePublisherMismatch(
                expected: requirement.publisherName,
                actual: evidence.publisherName
            )
        }
        let expectedThumb = requirement.certificateThumbprintSHA256.lowercased()
        let actualThumb = evidence.certificateThumbprintSHA256?.lowercased()
        guard actualThumb == expectedThumb else {
            state = .blocked("Impressão digital do certificado Authenticode divergente.")
            throw WindowsUpdateEngineError.authenticodeThumbprintMismatch(
                expected: expectedThumb,
                actual: actualThumb
            )
        }
    }

    private func validatePlainExistingDirectory(_ path: String) throws {
        try validatePathSyntaxAndAncestors(path)
        let attrs = pathInspector.attributes(at: path)
        if attrs.isReparsePoint {
            throw WindowsUpdateEngineError.reparsePointDetected(path)
        }
        guard attrs.exists, attrs.isDirectory else {
            throw WindowsUpdateEngineError.stagingParentMissingOrNotDirectory(path)
        }
    }

    private func validatePlainExistingFile(_ path: String) throws {
        try validatePathSyntaxAndAncestors(path)
        let attrs = pathInspector.attributes(at: path)
        if attrs.isReparsePoint {
            throw WindowsUpdateEngineError.reparsePointDetected(path)
        }
        guard attrs.exists, !attrs.isDirectory else {
            throw WindowsUpdateEngineError.unsafePath(path)
        }
    }

    private func validatePathSyntaxAndAncestors(_ path: String) throws {
        guard !path.isEmpty,
              !path.contains("\0"),
              !path.contains("\r"),
              !path.contains("\n") else {
            throw WindowsUpdateEngineError.unsafePath(path)
        }
        // Reject UNC network paths and explicit parent traversal segments.
        if path.hasPrefix("\\\\") || path.hasPrefix("//") {
            throw WindowsUpdateEngineError.unsafePath(path)
        }
        let segments = path.split(whereSeparator: { $0 == "/" || $0 == "\\" })
        if segments.contains("..") {
            throw WindowsUpdateEngineError.unsafePath(path)
        }
        #if os(Windows)
        guard Self.isLocalWindowsDrivePath(path) else {
            throw WindowsUpdateEngineError.unsafePath(path)
        }
        #endif

        // Walk every existing ancestor component to reject reparse points / junctions.
        for ancestor in Self.ancestorChain(of: path) {
            let attrs = pathInspector.attributes(at: ancestor)
            if attrs.exists && attrs.isReparsePoint {
                throw WindowsUpdateEngineError.reparsePointDetected(ancestor)
            }
        }
    }

    private func validateUserDataIsolation(
        stagingDir: String,
        installDir: String,
        preservedUserDataPaths: [String]
    ) throws {
        if Self.isSameOrSubpath(stagingDir, of: installDir) ||
           Self.isSameOrSubpath(installDir, of: stagingDir) {
            throw WindowsUpdateEngineError.userDataIsolationViolation(stagingDir)
        }
        for userPath in preservedUserDataPaths {
            try validatePathSyntaxAndAncestors(userPath)
            if Self.isSameOrSubpath(userPath, of: installDir) ||
               Self.isSameOrSubpath(installDir, of: userPath) ||
               Self.isSameOrSubpath(userPath, of: stagingDir) ||
               Self.isSameOrSubpath(stagingDir, of: userPath) {
                throw WindowsUpdateEngineError.userDataIsolationViolation(userPath)
            }
        }
    }

    static func isSafeSingleSegmentName(_ name: String) -> Bool {
        guard (1...120).contains(name.utf8.count),
              name != ".", name != "..",
              !name.contains("..") else { return false }
        return name.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
                || $0 == 45 || $0 == 46 || $0 == 95
        }
    }

    static func safePayloadFilename(from url: URL, version: LumiereSemVer) -> String {
        let candidate = url.lastPathComponent
        if isSafeSingleSegmentName(candidate),
           candidate.lowercased().hasSuffix(".exe") || candidate.lowercased().hasSuffix(".msi") {
            return candidate
        }
        return "Lumiere-Update-\(version).exe"
    }

    static func normalizePath(_ raw: String) -> String {
        #if os(Windows)
        var normalized = raw.replacingOccurrences(of: "/", with: "\\")
        // URL.path on Windows can start with a leading slash before drive letter ("/C:/...").
        if normalized.count >= 3,
           normalized.hasPrefix("\\"),
           normalized[normalized.index(after: normalized.startIndex)].isLetter,
           normalized[normalized.index(normalized.startIndex, offsetBy: 2)] == ":" {
            normalized.removeFirst()
        }
        while normalized.count > 3 && normalized.hasSuffix("\\") {
            normalized.removeLast()
        }
        return normalized
        #else
        var normalized = raw
        while normalized.count > 1 && normalized.hasSuffix("/") {
            normalized.removeLast()
        }
        return normalized
        #endif
    }

    static func isLocalWindowsDrivePath(_ path: String) -> Bool {
        guard path.count >= 3 else { return false }
        let chars = Array(path)
        let drive = chars[0]
        let isASCIILetter = (drive >= "A" && drive <= "Z") || (drive >= "a" && drive <= "z")
        return isASCIILetter && chars[1] == ":" && (chars[2] == "\\" || chars[2] == "/")
    }

    static func ancestorChain(of path: String) -> [String] {
        var result: [String] = []
        var current = normalizePath(path)
        while !current.isEmpty {
            result.append(current)
            #if os(Windows)
            if current.count <= 3 { break }
            guard let sep = current.lastIndex(of: "\\") else { break }
            let parent = String(current[..<sep])
            if parent.count == 2 && parent.hasSuffix(":") {
                result.append(parent + "\\")
                break
            }
            if parent == current { break }
            current = parent
            #else
            if current == "/" { break }
            guard let sep = current.lastIndex(of: "/") else { break }
            let parent = sep == current.startIndex ? "/" : String(current[..<sep])
            if parent == current { break }
            current = parent
            #endif
        }
        return result
    }

    static func isSameOrSubpath(_ candidate: String, of root: String) -> Bool {
        let lhs = normalizePath(candidate).lowercased()
        let rhs = normalizePath(root).lowercased()
        if lhs == rhs { return true }
        #if os(Windows)
        let prefix = rhs.hasSuffix("\\") ? rhs : rhs + "\\"
        #else
        let prefix = rhs.hasSuffix("/") ? rhs : rhs + "/"
        #endif
        return lhs.hasPrefix(prefix)
    }
}
