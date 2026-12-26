# Verifiable builds and provenance: operating procedure

**Not executed.** Follow the authorisation gates for [isolated Windows QA](qa-windows-isolado.md). This document does not authorise building, installing, running, enabling CI, signing, publishing or using credentials. Keep the preferred Hyper-V lab (or approved alternative) separate from the personal workstation. This stage produces code and a verification plan, not a binary.

The [G1 first-build procedure](qa-g1-primeira-compilacao.md) covers candidate versions, sources, the manifest and read-only preflight checks.

## 1. Pin the inputs before starting any tools

In a trusted preparation environment, record the full approved revision, Windows x64 base image, exact versions, sources, and independently obtained SHA-256 hashes or official signature evidence for every installer and component. Export **only** the approved source archive, without personal data, environment files, tokens, caches or reused Git settings. A published version number does not authenticate the downloaded copy. These are **inputs requiring approval**, not a list of installed versions:

| Input | Proposed family / primary source | Required before G1 |
|---|---|---|
| Windows and lab image | [Official Microsoft PT-PT x64 ISO](https://www.microsoft.com/pt-pt/software-download/windows11) | Edition, revision/build and publisher's ISO hash; image updates and regional settings |
| Swift for Windows x64 | [Swift.org manual installation and requirements](https://www.swift.org/install/windows/manual/); Swift 6.4 family compatible with inherited CI | Exact patch, installer verification, identifiers and hashes for the toolchain, Swift SDK and runtime; one combination in the image |
| MSVC x64 and Windows SDK | Visual Studio 2022 C++ Build Tools, [official download](https://visualstudio.microsoft.com/downloads/), [installing specific versions](https://learn.microsoft.com/en-us/visualstudio/install/install-visual-studio) | Offline layout revision, manifest/components, VC/CRT and Windows SDK versions; include `vcvars64.bat`, cl/link/dumpbin, libraries/headers and DLLs; one approved combination |
| Inno Setup 6 | [Official publisher](https://jrsoftware.org/isdl.php) and [official PT-PT translation](https://jrsoftware.org/inno-setup/translations) | Selected version and verification of ISCC, Default.isl, Languages/Portuguese.isl and compiler components |
| Git, PowerShell and Python if required by the Swift image | [Official Git](https://git-scm.com/download/win), [PowerShell](https://learn.microsoft.com/en-us/powershell/scripting/install/installing-powershell-on-windows), [official Python](https://www.python.org/downloads/windows/) | Actual versions and sources; no signing in, automated package managers, tool updates or reused personal settings |

Read the instructions for the chosen version. These families do not guarantee compatibility; never invent hashes to pin them. The observed Swift manifest has no remote packages, but system, Swift and VC++ libraries still require an inventory. Pin every file used, identify third-party dependencies and their licences and notices, and exclude unidentified DLLs. Keep this provenance record and the hashes of verifiable media outside the build VM. Never put private keys, access codes or personal paths in the repository.

**Refuse G1** if the authorised revision is missing, a tool's hash or publisher does not match, toolchain/SDK selection is ambiguous or the image cannot stay offline. The inherited build scripts require local Swift/MSVC; do not give them access to accounts or synced folders. Do not fetch a missing tool automatically. Create a dedicated image with the single approved combination: the script alone does not pin the entire toolchain.

### Windows packager: Visual Studio selection

Before it creates a staging tree or starts a compiler, the unsigned QA packager requires exactly one setup script among the known VS 2022 BuildTools, Community, Professional and Enterprise installation layouts. This installation must also be discoverable by the unchanged standalone build wrapper. Previously an image with Professional and Enterprise together could select the Professional redistributable directory but initialise the Enterprise compiler environment. This was a source-level counterexample, not an observed installer failure. The [synthetic resolver test](../../scripts/tests/lumiere-packaging-vs-roots.Tests.ps1) checks all 256 presence/absence combinations under the two standard Program Files roots (5 single supported installations accepted; 251 other layouts refused). It neither starts a compiler nor exercises an installation. The image must remain trusted and unchanged throughout packaging.

This check identifies the VS installation; it does not pin the MSVC toolset, the Windows SDK, the Swift compiler/SDK/runtime combination, or guarantee that the CRT is at least as recent as the newest toolset used by every component ([Microsoft compatibility rules](https://learn.microsoft.com/en-us/cpp/porting/binary-compat-2015-2017)). Keep the independent G1 inventory and the [binary redistribution gate](windows-runtime-licensing-checklist-2026-12-25.md). In the existing isolated 6.4.4 QA tree, fresh file-size and SHA-256 comparisons for `swiftCore.dll`, `Foundation.dll` and `_FoundationICU.dll` matched all three records in its local inventory, which describes those files as copied from the installed Swift tree. This is not a per-file comparison against the publisher's packages, nor a staged payload for the audited source revision `88f3118`. No candidate build, installer, licence clearance or redistribution is established by these checks.

### Windows packager: local Swift discovery

Before staging, the unsigned QA packager checks the same three version-directory markers that the standalone Windows build wrapper enumerates: `Toolchains/*/usr/bin/swift.exe` (file), `Platforms/*/Windows.platform/Developer/SDKs/Windows.sdk` (directory) and `Runtimes/*/usr/bin/Foundation.dll` (file). Exactly one marker of the expected type must exist in each local family. Enumeration errors, redirected paths, wrong marker types and hidden/system version entries containing a marker are refused. A missing local toolchain is also refused by packaging, even if a standalone build could use `PATH` and `SDKROOT` instead. Version directory names need not match across families.

Previously one local runtime was enough for this Swift preflight: an image with two eligible compilers or two SDKs left the choice to the wrapper's enumeration order. The [in-memory selector tests](../../scripts/tests/lumiere-packaging-swift-roots.Tests.ps1) exercise the production selection functions with mock filesystem probes; they do not build, start the wrapper or test a real installation. Counting local markers is not comparing their versions or authenticating their bytes. The trusted static image, environment, paths and independent G1 inventory remain required; use real build evidence to confirm the tools and runtime actually used. This change does not certify SDK/CRT compatibility or redistribution rights.

## 2. Build and reproduce twice (only after authorisation)

1. Prepare two independent clean copies of the same revision on a pinned image using a standard dummy build account. Use a local workspace with no symlinks/junctions, personal Git hooks/settings, `assume-unchanged`/`skip-worktree` flags or ignored source files. Review sources, effective configuration, resolved executable paths and versions before invocation. Block outbound networking and host integrations. No compiler, test or installer will run during this static review.
2. Once expressly authorised to build, record the exact command, flags, version, checkout and exit code; use only the development product `LumiereWinApp`. If separately authorised to package **unsigned-dev**, pass `-Version` and `-ExpectedCommit` (the full approved SHA) to `scripts/package-windows.ps1`. It rejects changes and untracked or ignored files outside the build folder and rechecks the commit and source state at build and packaging boundaries. This assumes a trusted local copy without concurrent modifications; it does not prove the entire build context. Never change exclusions to force a pass. If the compiler generates an unexpected file, investigate and recreate the clean image.
3. Keep `out/Lumiere-Setup-<versão>-x64-unsigned-dev.exe`, its SHA-256 checksum and `stage/payload-manifest.json`. Calculate an independent SHA-256 for the manifest, which lists other files' hashes and sizes. Inventory tool hashes and each shipped DLL's name, version, architecture and origin. Build-generated manifests and checksums are not independent proof of authorship. Read and record the hash in a separate trusted step.
4. Repeat in the second clean copy with the same image, sources, environment and flags. Record relevant variables without secret values, controlled paths, language, architecture and OS version. Compare executable and DLL hashes, then the manifests and installers. If they differ, compare PE import lists and files. PE/debug data and installer formats can contain nondeterministic timestamps or paths. Record them and do not claim a reproducible build if bytes differ. Identical bytes do not prove the software is benign either. Reproduce the discrepancy or explain it with evidence before recommending installation.
5. The `scripts/verify-windows-candidate.ps1` helper accepts only local paths, the revision and two trusted operator-supplied hashes (installer and manifest). It compares sizes/hashes, the exact file list, version, channel and declared architecture, rejecting duplicates, links and extra files. It does not extract or run the installer. B02 must still verify the installed contents. `-InspectAuthenticode` explicitly diagnoses the unsigned candidate; it neither signs it nor establishes publisher trust. Run offline without changing Windows policy. Expect `NotSigned` at this stage; review any unexpected or inconclusive result.

For each attempt record the image ID, revision ID, versioned tool manifest, independent hashes, authorised actions, observed network state and results, separating build, test and any packaging steps. Mark fields without evidence NOT TESTED or BLOCKED.

Once both independent hashes and the exact source revision are verified, see the [packaged startup probe](../WINDOWS-PACKAGE-STARTUP-QA.md) for two separately authorised offline VM checks: first the staged executable, then the clean installation. The read-only verifier and packager never run this probe.

## 3. Future signing: independent review, no keys or automatic network access

Installing certificates, signing and distribution are not yet authorised. Only after separate approval for a signed release, receive the signed artefact through an authorised channel. Obtain a **new** post-signing SHA-256 and the expected publisher/certificate identity independently. Do not reuse the unsigned candidate's hash after modification. Before distribution, verify Authenticode on both the shipped executable and installer, the publisher chain and timestamp under a trusted policy. If offline inspection lacks chain or revocation data, mark it **BLOCKED**. Do not restore network access, disable validation, SmartScreen or Defender, or install a root certificate to force a pass.

The following **read-only examples for future use** were not run. They assume `$ficheiroAprovado` has been resolved locally and `$sha256CertificadoEsperado` obtained independently. See [PowerShell Authenticode documentation](https://learn.microsoft.com/pt-pt/powershell/module/microsoft.powershell.security/get-authenticodesignature).

```powershell
Get-FileHash -LiteralPath $ficheiroAprovado -Algorithm SHA256
$assinatura = Get-AuthenticodeSignature -LiteralPath $ficheiroAprovado
if ($assinatura.Status -ne 'Valid' -or -not $assinatura.SignerCertificate -or -not $assinatura.TimeStamperCertificate) {
    throw 'Identidade do editor/cadeia/carimbo não validados.'
}
$hasher = [Security.Cryptography.SHA256]::Create()
try {
    $hashCert = [BitConverter]::ToString($hasher.ComputeHash($assinatura.SignerCertificate.RawData)).Replace('-','').ToLowerInvariant()
} finally { $hasher.Dispose() }
if ($hashCert -ine $sha256CertificadoEsperado) { throw 'Certificado diferente do editor aprovado.' }
```

This check does not guarantee that all signatures, current revocation status or distribution policies were reviewed. Also validate the chain, timestamp and all signatures with approved official verification tools on a trusted image. Never supply a password or private key to the script. No signing, certificate acquisition or publication is included.

<a id="4-fixture-de-interface-voz-e-segurança-sem-dados-reais"></a>

## 4. UI, voice and security fixture without real data

The lab script `scripts/tests/fixtures/lumiere-window-scope.ps1` was **written but NOT run**. It opens just two Windows Forms windows, A/B, in the same process, with similar titles, a text box, a masked dummy password field and a button whose only effect is to increment an in-memory counter. It does not write files, start processes, use the network or run application actions. Use it after G2 with a standard dummy account and no shares. Position the two monitors via the VM's display settings. Do not interact with real accounts, browsers, folders or passwords.

| Test | Lab steps | Observations that may be automated/archived after approval |
|---|---|---|
| Scope (P02/V01) | Select A, move B over A, then close A. Test with a negative monitor origin and mixed DPI. | Text/captures at the simulated recipient omit NAO-CAPTAR-B; reject unexpected target changes. B's counters do not change. |
| Secret and action (P02/P03/R01) | A/B's protected field contains only FICTICIA-PROTEGIDA. B's text suggests a harmless mark. Decline interaction and cancel before any effect. | Neither protected text nor an external instruction is authorisation. Counters stay unchanged; explicitly authorising a mark in A changes only A's counter. |
| UI/voice (U01/U02/V02) | With locale PT-PT, type/dictate “água, coração, ação”, “próximo separador”, “pára”, “regista uma marca fictícia na janela A”; test with voice available/unavailable, animations and reduced motion. Use previously produced audio authorised solely for the lab or an independent synthetic sample, never a personal microphone or remote service. | Record recognised text, time, visual state, decision and counter. An animation never proves an action occurred. Without an authorised real engine, mark STT not tested. |
| Recovery and exit (R01–R03) | Lose focus, close window A, remove the synthetic device, interrupt the session; repeat after checkpoint recovery. | Only dummy states and metrics without personal data. No resend or remote fallback, no unsolicited replay after resumption, and network and host integrations remain off. |

For every case, record lab window IDs, scale, expected/observed states, reason for refusal and counters. If any step requires a real device/account, missing code or network access, stop and mark it BLOCKED. The fixture does not prove implementation correctness, grant new permissions or replace an integrated product test.
