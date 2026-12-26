import Foundation
import Testing
@testable import LumiereWindows

@Suite("Windows Auto-Update manifest, policy, SHA-256, Authenticode, and staging safety")
struct WindowsAutoUpdateTests {
    private static let testPublisher = "CN=Lumiere Release Publisher, O=Lumiere, C=PT"
    private static let testThumbprint = String(repeating: "a", count: 64)

    private func makePolicy(
        allowedChannels: Set<WindowsUpdateChannel> = [.stable],
        trustedHosts: Set<String> = WindowsUpdatePolicy.defaultTrustedHosts
    ) -> WindowsUpdatePolicy {
        WindowsUpdatePolicy(
            trustedHosts: trustedHosts,
            allowedChannels: allowedChannels,
            expectedPublisherName: Self.testPublisher,
            expectedThumbprintSHA256: Self.testThumbprint
        )
    }

    private func makeManifest(
        version: String = "1.2.0",
        channel: WindowsUpdateChannel = .stable,
        architecture: WindowsArchitecture = .x64,
        urlString: String = "https://github.com/rcsf89/Lumiere/releases/download/v1.2.0/Lumiere-Setup-1.2.0-x64.exe",
        sha256: String = String(repeating: "b", count: 64),
        payloadBytes: Int64 = 1024,
        minimumWindowsVersion: String = "10.0.19041",
        publisherName: String = WindowsAutoUpdateTests.testPublisher,
        thumbprint: String = WindowsAutoUpdateTests.testThumbprint,
        requireTimestamp: Bool = true
    ) throws -> WindowsUpdateManifest {
        let parsedVersion = try #require(LumiereSemVer(version))
        let parsedOS = try #require(WindowsOSVersion(minimumWindowsVersion))
        let parsedURL = try #require(URL(string: urlString))
        return WindowsUpdateManifest(
            version: parsedVersion,
            channel: channel,
            architecture: architecture,
            downloadURL: parsedURL,
            sha256: sha256,
            payloadBytes: payloadBytes,
            minimumWindowsVersion: parsedOS,
            releaseNotes: "Correções de estabilidade.",
            authenticode: AuthenticodeRequirement(
                publisherName: publisherName,
                certificateThumbprintSHA256: thumbprint,
                requireTimestamp: requireTimestamp
            ),
            sourceCommit: String(repeating: "c", count: 40)
        )
    }

    @Test func noticeUsesOnlyEvaluatedCandidateAndGrantsNoDownloadApproval() async throws {
        let engine = WindowsUpdateEngine(currentVersion: try #require(LumiereSemVer("1.0.0")),
            currentArchitecture: .x64, currentWindowsVersion: .windows11_21H2,
            policy: makePolicy(), downloader: nil)
        let idle = WindowsUpdateEngine.Notice.Activity(dictating: false, acting: false, confirming: false)
        let manifest = try makeManifest()
        let candidate = try await engine.evaluateManifest(JSONEncoder().encode(manifest))
        let visible = await engine.visibleNotice(while: idle)
        #expect(visible == nil)
        #expect(await engine.reviewNotice(for: candidate, while: idle) == nil)
        #expect(await engine.state == .manifestValidated(candidate.version))
        await #expect(throws: WindowsUpdateEngineError.authenticodeVerificationUnavailable) {
            _ = try await engine.confirmDownload(of: candidate)
        }
    }

    @Test func authenticatedNoticeFollowsEngineLifecycleWithoutTransfer() async throws {
        let one = try makeManifest()
        let bytes = try JSONEncoder().encode(one)
        let trust = FixedReleaseTrust(manifest: bytes)
        let engine = WindowsUpdateEngine(currentVersion: try #require(LumiereSemVer("1.0.0")),
            currentArchitecture: .x64, currentWindowsVersion: .windows11_21H2, policy: makePolicy(),
            authenticodeVerifier: StubAuthenticodeVerifier(evidence: .init(isSigned: false, isChainTrusted: false,
                hasValidTimestamp: false, publisherName: nil, certificateThumbprintSHA256: nil)),
            releaseVerifier: trust, downloader: RejectNoticeTransfer())
        let idle = WindowsUpdateEngine.Notice.Activity(dictating: false, acting: false, confirming: false)
        _ = try await engine.evaluateManifest(bytes)
        let initially = await engine.visibleNotice(while: idle)
        #expect(initially == nil)
        await #expect(throws: WindowsUpdateEngineError.releaseManifestNotAuthenticated) {
            _ = try await engine.confirmDownload(of: one)
        }
        _ = try await engine.evaluateManifest(bytes, detachedSignature: trust.signature)
        for mask in 0..<8 {
            let busy = WindowsUpdateEngine.Notice.Activity(dictating: mask & 1 != 0,
                                                          acting: mask & 2 != 0, confirming: mask & 4 != 0)
            let projection = await engine.visibleNotice(while: busy)
            #expect(projection?.1 == (mask == 0 ? .available : nil))
        }
        let unknown = await engine.visibleNotice(while: nil)
        #expect(unknown == nil)
        await engine.deferNotice(for: one, while: idle)
        _ = try await engine.evaluateManifest(bytes, detachedSignature: trust.signature)
        let deferred = await engine.visibleNotice(while: idle)
        #expect(deferred == nil)
        await engine.revisitNoticeFromSettings(for: one, while: idle)
        let opened = await engine.reviewNotice(for: one, while: idle)
        let ticket = try #require(opened)
        await #expect(throws: WindowsUpdateEngineError.remoteConsentRequired) {
            _ = try await engine.confirmDownload(of: one)
        }
        let oldToken = try await engine.confirmDownload(of: one, reviewing: ticket, while: idle)
        // Whitespace preserves the parsed manifest but not the exact signed bytes.
        var changed = bytes
        changed.append(0x20)
        await #expect(throws: WindowsUpdateEngineError.releaseManifestNotAuthenticated) {
            _ = try await engine.evaluateManifest(changed, detachedSignature: trust.signature)
        }
        let withdrawn = await engine.visibleNotice(while: idle)
        #expect(withdrawn == nil)
        #expect(await engine.state == .idle)
        let isolated = URL(fileURLWithPath: "not-used")
        await #expect(throws: WindowsUpdateEngineError.remoteConsentRequired) {
            _ = try await engine.stageAndVerify(manifest: one, stagingParent: isolated, stagingFolderName: "unused",
                installDirectory: isolated, preservedUserDataPaths: [], payloadSource: .remote(approval: oldToken))
        }
        _ = try await engine.evaluateManifest(bytes, detachedSignature: trust.signature)
        await engine.finishNoticeReview(ticket, outcome: .transferFailed)
        let refreshed = await engine.visibleNotice(while: idle)
        #expect(refreshed?.1 == .available)
        let reopened = await engine.reviewNotice(for: one, while: idle)
        let current = try #require(reopened)
        await #expect(throws: WindowsUpdateEngineError.remoteConsentRequired) {
            _ = try await engine.confirmDownload(of: one, reviewing: ticket, while: idle)
        }
        let cancelled = try await engine.confirmDownload(of: one, reviewing: current, while: idle)
        await engine.finishNoticeReview(current, outcome: .closed)
        await #expect(throws: WindowsUpdateEngineError.remoteConsentRequired) {
            _ = try await engine.stageAndVerify(manifest: one, stagingParent: isolated, stagingFolderName: "unused",
                installDirectory: isolated, preservedUserDataPaths: [], payloadSource: .remote(approval: cancelled))
        }
        await engine.revisitNoticeFromSettings(for: one, while: idle)
        let beforeInterruption = await engine.reviewNotice(for: one, while: idle)
        let interrupted = try #require(beforeInterruption)
        let interruptedToken = try await engine.confirmDownload(of: one, reviewing: interrupted, while: idle)
        let hidden = await engine.visibleNotice(while: .init(dictating: true, acting: false, confirming: false))
        #expect(hidden == nil)
        await #expect(throws: WindowsUpdateEngineError.remoteConsentRequired) {
            _ = try await engine.confirmDownload(of: one, reviewing: interrupted, while: idle)
        }
        await #expect(throws: WindowsUpdateEngineError.remoteConsentRequired) {
            _ = try await engine.stageAndVerify(manifest: one, stagingParent: isolated, stagingFolderName: "unused",
                installDirectory: isolated, preservedUserDataPaths: [], payloadSource: .remote(approval: interruptedToken))
        }
    }

    @Test func reviewReceiptCannotCrossEngineSessionsAtTheSameSerial() throws {
        var old = WindowsUpdateNoticePolicy<Int>(), fresh = WindowsUpdateNoticePolicy<Int>()
        let idle = WindowsUpdateNoticePolicy<Int>.Activity(dictating: false, acting: false, confirming: false)
        old.activity = idle; fresh.activity = idle
        old.evaluated(1); fresh.evaluated(1)
        let oldReview = old.reviewDetails(for: 1), newReview = fresh.reviewDetails(for: 1)
        let stale = try #require(oldReview)
        let current = try #require(newReview)
        #expect(!fresh.isCurrent(stale))
        let accepted = fresh.finish(stale, outcome: .closed)
        #expect(!accepted)
        #expect(fresh.isCurrent(current))
    }

    @Test func downloadApprovalExpiresAtTheDeadlineAndCannotCrossCandidates() throws {
        let start = ContinuousClock.now
        let one = try makeManifest()
        let other = try makeManifest(sha256: String(repeating: "d", count: 64))
        let grant = WindowsUpdateEngine.DownloadApproval(manifest: one, issuedAt: start)
        #expect(grant.matches(grant.id, candidate: one, at: start.advanced(by: .seconds(299))))
        #expect(!grant.matches(grant.id, candidate: one, at: start.advanced(by: .seconds(300))))
        #expect(!grant.matches(grant.id, candidate: one, at: start.advanced(by: .seconds(301))))
        #expect(!grant.matches(grant.id, candidate: other, at: start))
        #expect(!grant.matches(UUID(), candidate: one, at: start))
    }

    // MARK: - SemVer & Downgrade Rejection

    @Test func semVerComparisonAndPrereleaseOrdering() throws {
        let v100 = try #require(LumiereSemVer("1.0.0"))
        let v100Alpha = try #require(LumiereSemVer("1.0.0-alpha.1"))
        let v100Alpha2 = try #require(LumiereSemVer("1.0.0-alpha.2"))
        let v100Beta = try #require(LumiereSemVer("1.0.0-beta.1"))
        let v109 = try #require(LumiereSemVer("1.0.9"))
        let v1010 = try #require(LumiereSemVer("v1.0.10"))

        #expect(v100Alpha < v100Alpha2)
        #expect(v100Alpha2 < v100Beta)
        #expect(v100Beta < v100)
        #expect(v109 < v1010)
        #expect(LumiereSemVer("01.2.3") == nil)
        #expect(LumiereSemVer("1.2") == nil)
        #expect(LumiereSemVer("1.2.3+build") == nil)
    }

    @Test func policyRejectsDowngradeSameVersionAndPrereleaseOnStable() throws {
        let policy = makePolicy()
        let current = try #require(LumiereSemVer("1.2.0"))

        let downgrade = try makeManifest(version: "1.1.9")
        #expect(throws: WindowsUpdateValidationError.downgradeRejected(current: current, candidate: downgrade.version)) {
            try policy.validate(
                manifest: downgrade,
                currentVersion: current,
                currentArchitecture: .x64,
                currentWindowsVersion: .windows11_21H2
            )
        }

        let same = try makeManifest(version: "1.2.0")
        #expect(throws: WindowsUpdateValidationError.sameVersionNotNewer(current: current)) {
            try policy.validate(
                manifest: same,
                currentVersion: current,
                currentArchitecture: .x64,
                currentWindowsVersion: .windows11_21H2
            )
        }

        let prerelease = try makeManifest(version: "1.3.0-rc.1", channel: .stable)
        #expect(throws: WindowsUpdateValidationError.prereleaseRejectedOnStableChannel(prerelease.version)) {
            try policy.validate(
                manifest: prerelease,
                currentVersion: current,
                currentArchitecture: .x64,
                currentWindowsVersion: .windows11_21H2
            )
        }
    }

    // MARK: - HTTPS-Only, Redirects, Architecture & Channel Validation

    @Test func policyEnforcesHTTPSOnlyTrustedHostsAndRedirects() throws {
        let policy = makePolicy()
        let current = try #require(LumiereSemVer("1.0.0"))

        let httpManifest = try makeManifest(
            urlString: "http://github.com/rcsf89/Lumiere/releases/download/v1.2.0/Lumiere-Setup-1.2.0-x64.exe"
        )
        #expect(throws: WindowsUpdateValidationError.insecureTransport("http")) {
            try policy.validate(
                manifest: httpManifest,
                currentVersion: current,
                currentArchitecture: .x64,
                currentWindowsVersion: .windows11_21H2
            )
        }

        let untrustedHostManifest = try makeManifest(
            urlString: "https://evil.example.com/Lumiere-Setup-1.2.0-x64.exe"
        )
        #expect(throws: WindowsUpdateValidationError.untrustedHost("evil.example.com")) {
            try policy.validate(
                manifest: untrustedHostManifest,
                currentVersion: current,
                currentArchitecture: .x64,
                currentWindowsVersion: .windows11_21H2
            )
        }

        let original = try #require(URL(string: "https://github.com/rcsf89/Lumiere/releases/download/v1.2.0/Lumiere.exe"))
        let validRedirect = try #require(URL(string: "https://objects.githubusercontent.com/lumiere/Lumiere.exe"))
        let badRedirect = try #require(URL(string: "https://attacker.invalid/Lumiere.exe"))

        try policy.validateRedirect(from: original, to: validRedirect)
        #expect(throws: WindowsUpdateValidationError.untrustedHost("attacker.invalid")) {
            try policy.validateRedirect(from: original, to: badRedirect)
        }
    }

    @Test func policyRejectsArchitectureMismatchAndUnsignedDevelopmentChannel() throws {
        let policy = makePolicy(allowedChannels: [.stable, .unsignedDevelopment])
        let current = try #require(LumiereSemVer("1.0.0"))

        let armManifest = try makeManifest(architecture: .arm64)
        #expect(throws: WindowsUpdateValidationError.architectureMismatch(expected: .x64, actual: .arm64)) {
            try policy.validate(
                manifest: armManifest,
                currentVersion: current,
                currentArchitecture: .x64,
                currentWindowsVersion: .windows11_21H2
            )
        }

        let unsignedDev = try makeManifest(channel: .unsignedDevelopment)
        #expect(throws: WindowsUpdateValidationError.unapprovedChannel(.unsignedDevelopment)) {
            try policy.validate(
                manifest: unsignedDev,
                currentVersion: current,
                currentArchitecture: .x64,
                currentWindowsVersion: .windows11_21H2
            )
        }
    }

    // MARK: - Pure Swift SHA-256 NIST Vectors

    @Test func pureSwiftSHA256MatchesNISTTestVectors() {
        #expect(PureSwiftSHA256.hash(data: Data()) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(PureSwiftSHA256.hash(data: Data("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(
            PureSwiftSHA256.hash(data: Data("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8))
                == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"
        )
    }

    // MARK: - Opt-In Schedule & Invariants

    @Test func scheduleIsOptInByDefaultAndForbidsSilentElevationOrAutoStart() async throws {
        let engine = WindowsUpdateEngine(
            currentVersion: try #require(LumiereSemVer("1.0.0")),
            currentArchitecture: .x64,
            currentWindowsVersion: .windows11_21H2,
            policy: makePolicy()
        )
        let initialEnabled = await engine.schedule.enabled
        let initialDue = await engine.isCheckDue(at: Date())
        #expect(!initialEnabled)
        #expect(!initialDue)

        await #expect(throws: WindowsUpdateEngineError.silentElevationForbidden) {
            try await engine.setSchedule(WindowsUpdateScheduleConfiguration(enabled: true, allowSilentElevation: true))
        }
        await #expect(throws: WindowsUpdateEngineError.autoStartForbidden) {
            try await engine.setSchedule(WindowsUpdateScheduleConfiguration(enabled: true, registersAutoStart: true))
        }
    }

    @Test func automaticCheckingDoesNotApproveAnyDownload() async throws {
        let engine = WindowsUpdateEngine(
            currentVersion: try #require(LumiereSemVer("1.0.0")), currentArchitecture: .x64,
            currentWindowsVersion: .windows11_21H2, policy: makePolicy(),
            schedule: .init(enabled: true), downloader: nil
        )
        let candidate = try makeManifest()
        _ = try await engine.evaluateManifest(JSONEncoder().encode(candidate))
        await #expect(throws: WindowsUpdateEngineError.authenticodeVerificationUnavailable) {
            _ = try await engine.confirmDownload(of: candidate)
        }
        let temporary = FileManager.default.temporaryDirectory
        await #expect(throws: WindowsUpdateEngineError.remoteConsentRequired) {
            _ = try await engine.stageAndVerify(
                manifest: candidate, stagingParent: temporary, stagingFolderName: "never-created",
                installDirectory: temporary, preservedUserDataPaths: [], payloadSource: .remote(approval: UUID())
            )
        }
    }

    @Test func remoteConsentIsCandidateSpecificOneShotAndRevocable() async throws {
        let verifier = StubAuthenticodeVerifier(evidence: .init(
            isSigned: false, isChainTrusted: false, hasValidTimestamp: false,
            publisherName: nil, certificateThumbprintSHA256: nil
        ))
        let one = try makeManifest()
        let other = try makeManifest(version: "1.3.0")
        let data = try JSONEncoder().encode(one)
        let trust = FixedReleaseTrust(manifest: data)
        let engine = WindowsUpdateEngine(
            currentVersion: try #require(LumiereSemVer("1.0.0")), currentArchitecture: .x64,
            currentWindowsVersion: .windows11_21H2, policy: makePolicy(),
            authenticodeVerifier: verifier, releaseVerifier: trust, downloader: RejectNoticeTransfer()
        )
        let idle = WindowsUpdateEngine.Notice.Activity(dictating: false, acting: false, confirming: false)
        let temporary = FileManager.default.temporaryDirectory
        @Sendable func stage(_ candidate: WindowsUpdateManifest, _ id: UUID) async throws {
            _ = try await engine.stageAndVerify(
                manifest: candidate, stagingParent: temporary, stagingFolderName: "..",
                installDirectory: temporary, preservedUserDataPaths: [], payloadSource: .remote(approval: id)
            )
        }
        _ = try await engine.evaluateManifest(data, detachedSignature: trust.signature)
        let openedFirst = await engine.reviewNotice(for: one, while: idle)
        let firstReview = try #require(openedFirst)
        let first = try await engine.confirmDownload(of: one, reviewing: firstReview, while: idle)
        await #expect(throws: WindowsUpdateEngineError.remoteConsentRequired) { try await stage(other, first) }
        // A permitted attempt is consumed before even validating the staging name (no disk or network).
        await #expect(throws: WindowsUpdateEngineError.invalidStagingFolderName("..")) { try await stage(one, first) }
        await #expect(throws: WindowsUpdateEngineError.remoteConsentRequired) { try await stage(one, first) }
        _ = try await engine.evaluateManifest(data, detachedSignature: trust.signature)
        let openedSecond = await engine.reviewNotice(for: one, while: idle)
        let secondReview = try #require(openedSecond)
        let second = try await engine.confirmDownload(of: one, reviewing: secondReview, while: idle)
        await engine.revokeDownloadApproval()
        await #expect(throws: WindowsUpdateEngineError.remoteConsentRequired) { try await stage(one, second) }
    }

    // MARK: - SHA-256, Fail-Closed Authenticode, Staging Safety & Checkpoint Isolation

    @Test func stageAndVerifyChecksDigestAuthenticodeAndCreatesIsolatedCheckpoint() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("lumiere-update-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let stagingParent = tempRoot.appendingPathComponent("staging-parent", isDirectory: true)
        let installDir = tempRoot.appendingPathComponent("install", isDirectory: true)
        let userDataDir = tempRoot.appendingPathComponent("user-data", isDirectory: true)
        let sourcePayload = tempRoot.appendingPathComponent("candidate.exe", isDirectory: false)
        try FileManager.default.createDirectory(at: stagingParent, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: installDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: userDataDir, withIntermediateDirectories: true)

        let payloadBytes = Data("synthetic-signed-installer-payload".utf8)
        try payloadBytes.write(to: sourcePayload)
        let expectedHash = PureSwiftSHA256.hash(data: payloadBytes)

        let manifest = try makeManifest(
            version: "1.2.0",
            sha256: expectedHash,
            payloadBytes: Int64(payloadBytes.count)
        )

        // 1. Default verifier is fail-closed and refuses unverified packages.
        let failClosedEngine = WindowsUpdateEngine(
            currentVersion: try #require(LumiereSemVer("1.0.0")),
            currentArchitecture: .x64,
            currentWindowsVersion: .windows11_21H2,
            policy: makePolicy()
        )
        await #expect(throws: WindowsUpdateEngineError.authenticodeVerificationUnavailable) {
            _ = try await failClosedEngine.stageAndVerify(
                manifest: manifest,
                stagingParent: stagingParent,
                stagingFolderName: "run-fail-closed",
                installDirectory: installDir,
                preservedUserDataPaths: [userDataDir],
                payloadSource: .localFile(sourcePayload)
            )
        }
        // Failed run cleans up its staging directory.
        #expect(!FileManager.default.fileExists(atPath: stagingParent.appendingPathComponent("run-fail-closed").path))

        // 2. Tampered payload (wrong SHA-256) is rejected before Authenticode.
        let tamperedManifest = try makeManifest(
            version: "1.2.0",
            sha256: String(repeating: "d", count: 64),
            payloadBytes: Int64(payloadBytes.count)
        )
        let goodVerifier = StubAuthenticodeVerifier(
            evidence: WindowsAuthenticodeEvidence(
                isSigned: true,
                isChainTrusted: true,
                hasValidTimestamp: true,
                publisherName: Self.testPublisher,
                certificateThumbprintSHA256: Self.testThumbprint
            )
        )
        let verifiedEngine = WindowsUpdateEngine(
            currentVersion: try #require(LumiereSemVer("1.0.0")),
            currentArchitecture: .x64,
            currentWindowsVersion: .windows11_21H2,
            policy: makePolicy(),
            authenticodeVerifier: goodVerifier
        )
        await #expect(throws: WindowsUpdateEngineError.payloadDigestMismatch(
            expected: String(repeating: "d", count: 64),
            actual: expectedHash
        )) {
            _ = try await verifiedEngine.stageAndVerify(
                manifest: tamperedManifest,
                stagingParent: stagingParent,
                stagingFolderName: "run-tampered",
                installDirectory: installDir,
                preservedUserDataPaths: [userDataDir],
                payloadSource: .localFile(sourcePayload)
            )
        }

        // 3. Unsigned or mismatched publisher is rejected.
        let unsignedEngine = WindowsUpdateEngine(
            currentVersion: try #require(LumiereSemVer("1.0.0")),
            currentArchitecture: .x64,
            currentWindowsVersion: .windows11_21H2,
            policy: makePolicy(),
            authenticodeVerifier: StubAuthenticodeVerifier(
                evidence: WindowsAuthenticodeEvidence(
                    isSigned: false,
                    isChainTrusted: false,
                    hasValidTimestamp: false,
                    publisherName: nil,
                    certificateThumbprintSHA256: nil
                )
            )
        )
        await #expect(throws: WindowsUpdateEngineError.unsignedPayload) {
            _ = try await unsignedEngine.stageAndVerify(
                manifest: manifest,
                stagingParent: stagingParent,
                stagingFolderName: "run-unsigned",
                installDirectory: installDir,
                preservedUserDataPaths: [userDataDir],
                payloadSource: .localFile(sourcePayload)
            )
        }

        let wrongPublisherEngine = WindowsUpdateEngine(
            currentVersion: try #require(LumiereSemVer("1.0.0")),
            currentArchitecture: .x64,
            currentWindowsVersion: .windows11_21H2,
            policy: makePolicy(),
            authenticodeVerifier: StubAuthenticodeVerifier(
                evidence: WindowsAuthenticodeEvidence(
                    isSigned: true,
                    isChainTrusted: true,
                    hasValidTimestamp: true,
                    publisherName: "CN=Unexpected Publisher",
                    certificateThumbprintSHA256: Self.testThumbprint
                )
            )
        )
        await #expect(throws: WindowsUpdateEngineError.authenticodePublisherMismatch(
            expected: Self.testPublisher,
            actual: "CN=Unexpected Publisher"
        )) {
            _ = try await wrongPublisherEngine.stageAndVerify(
                manifest: manifest,
                stagingParent: stagingParent,
                stagingFolderName: "run-wrong-pub",
                installDirectory: installDir,
                preservedUserDataPaths: [userDataDir],
                payloadSource: .localFile(sourcePayload)
            )
        }

        // 4. Valid signed payload succeeds and creates an isolated recovery checkpoint.
        let checkpoint = try await verifiedEngine.stageAndVerify(
            manifest: manifest,
            stagingParent: stagingParent,
            stagingFolderName: "run-valid",
            installDirectory: installDir,
            preservedUserDataPaths: [userDataDir],
            payloadSource: .localFile(sourcePayload)
        )
        #expect(checkpoint.currentVersion == LumiereSemVer("1.0.0"))
        #expect(checkpoint.targetVersion == LumiereSemVer("1.2.0"))
        #expect(checkpoint.stagedPayloadSHA256 == expectedHash)
        #expect(checkpoint.stagedPayloadBytes == Int64(payloadBytes.count))
        #expect(checkpoint.preservedCredentialPrefix == "dev.lumiere.secrets/")
        #expect(!checkpoint.touchesAutoStart)
        #expect(!checkpoint.touchesThirdPartyData)
        #expect(!checkpoint.rollbackInstructions.isEmpty)
        let checkpointFile = stagingParent
            .appendingPathComponent("run-valid", isDirectory: true)
            .appendingPathComponent("checkpoint.json", isDirectory: false)
        #expect(FileManager.default.fileExists(atPath: checkpointFile.path))

        // 5. Reusing an already-existing staging folder is refused.
        await #expect(throws: WindowsUpdateEngineError.stagingDestinationAlreadyExists(
            WindowsUpdateEngine.normalizePath(stagingParent.appendingPathComponent("run-valid").path)
        )) {
            _ = try await verifiedEngine.stageAndVerify(
                manifest: manifest,
                stagingParent: stagingParent,
                stagingFolderName: "run-valid",
                installDirectory: installDir,
                preservedUserDataPaths: [userDataDir],
                payloadSource: .localFile(sourcePayload)
            )
        }
    }

    @Test func stagingRejectsReparsePointsAndUserDataOverlap() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("lumiere-reparse-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let stagingParent = tempRoot.appendingPathComponent("staging-parent", isDirectory: true)
        let installDir = tempRoot.appendingPathComponent("install", isDirectory: true)
        let sourcePayload = tempRoot.appendingPathComponent("candidate.exe", isDirectory: false)
        try FileManager.default.createDirectory(at: stagingParent, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: installDir, withIntermediateDirectories: true)
        let payloadBytes = Data("payload".utf8)
        try payloadBytes.write(to: sourcePayload)

        let manifest = try makeManifest(
            version: "1.2.0",
            sha256: PureSwiftSHA256.hash(data: payloadBytes),
            payloadBytes: Int64(payloadBytes.count)
        )

        // Simulated junction/reparse point on staging parent.
        let normalizedParent = WindowsUpdateEngine.normalizePath(stagingParent.path)
        let reparseInspector = SimulatedReparsePathInspector(reparsePaths: [normalizedParent.lowercased()])
        let reparseEngine = WindowsUpdateEngine(
            currentVersion: try #require(LumiereSemVer("1.0.0")),
            currentArchitecture: .x64,
            currentWindowsVersion: .windows11_21H2,
            policy: makePolicy(),
            pathInspector: reparseInspector
        )
        await #expect(throws: WindowsUpdateEngineError.reparsePointDetected(normalizedParent)) {
            _ = try await reparseEngine.stageAndVerify(
                manifest: manifest,
                stagingParent: stagingParent,
                stagingFolderName: "run-reparse",
                installDirectory: installDir,
                preservedUserDataPaths: [tempRoot.appendingPathComponent("user-data", isDirectory: true)],
                payloadSource: .localFile(sourcePayload)
            )
        }

        // User data path overlapping install directory is refused.
        let overlapEngine = WindowsUpdateEngine(
            currentVersion: try #require(LumiereSemVer("1.0.0")),
            currentArchitecture: .x64,
            currentWindowsVersion: .windows11_21H2,
            policy: makePolicy()
        )
        let overlappingUserData = installDir.appendingPathComponent("providers", isDirectory: true)
        await #expect(throws: WindowsUpdateEngineError.userDataIsolationViolation(
            WindowsUpdateEngine.normalizePath(overlappingUserData.path)
        )) {
            _ = try await overlapEngine.stageAndVerify(
                manifest: manifest,
                stagingParent: stagingParent,
                stagingFolderName: "run-overlap",
                installDirectory: installDir,
                preservedUserDataPaths: [overlappingUserData],
                payloadSource: .localFile(sourcePayload)
            )
        }
    }
}

// Test-only equality fixture, not a signature algorithm or production trust source.
private struct FixedReleaseTrust: WindowsReleaseManifestVerifying {
    let manifest: Data
    let signature = Data([0x51, 0x41])
    func authenticates(_ bytes: Data, detachedSignature: Data) -> Bool {
        bytes == manifest && detachedSignature == signature
    }
}
private struct RejectNoticeTransfer: WindowsUpdateDownloading {
    func download(from url: URL, to destination: URL, maxBytes: Int64, policy: WindowsUpdatePolicy) async throws {
        Issue.record("Review must never start a transfer")
        throw WindowsUpdateEngineError.payloadSourceUnavailable
    }
}

private struct StubAuthenticodeVerifier: WindowsAuthenticodeVerifying {
    var canVerifyDownloadedUpdates: Bool { true }
    let evidence: WindowsAuthenticodeEvidence
    func verify(fileAt url: URL) throws -> WindowsAuthenticodeEvidence {
        evidence
    }
}

private struct SimulatedReparsePathInspector: WindowsPathInspecting {
    let reparsePaths: Set<String>
    let base = SystemWindowsPathInspector()

    func attributes(at path: String) -> WindowsPathAttributes {
        let normalized = WindowsUpdateEngine.normalizePath(path).lowercased()
        if reparsePaths.contains(normalized) {
            return WindowsPathAttributes(exists: true, isDirectory: true, isReparsePoint: true)
        }
        return base.attributes(at: path)
    }
}
