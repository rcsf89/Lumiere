# Packaged Windows startup probe (unsigned QA only)

**Purpose:** distinguish “the staged/installed executable really reached its diagnostic entry point” from “the installer or a static checker returned zero”. This is an opt-in, local test for a specific reviewed QA build, not a release or a test of the normal desktop UI. Packaging and the independent verifier never start the app.

## Preconditions

- Use a disposable, offline, x64 Windows VM, standard user, with no personal data, credentials, developer tools/runtimes on PATH, concurrent writers, or pre-existing Lumière processes. Do not disconnect or change the host to simulate this. Keep Defender/SmartScreen on. Do not proceed if Windows policy blocks the candidate.
- Obtain the expected candidate version, full commit SHA (which must contain this diagnostic), installer SHA-256 and manifest SHA-256 independently of the files being tested. Review the scripts from that pinned source; never run scripts supplied by a payload. A manifest and its own adjacent checksum are not independent provenance.
- Prepare the approved installer and its *separate* unchanged reference staging folder. This is the unsigned development channel only. Do not sign, publish, run an updater, start the installer silently, or enable automatic opening after installation.
- Only proceed with separate authorisation to execute each phase. Nothing here creates a VM, installs software, checks for updates or proves network isolation. Use trusted host-side/VM observation to record isolation and absence of unexpected processes; the diagnostic cannot attest those properties itself.

## Run the two phases separately

1. **Staging:** in the offline VM, run the reviewed script from outside the payload:

   ```powershell
   # Fill these five values from independent, approved build evidence.
   $candidate = @{
       Installer = $approvedInstallerPath
       StageDirectory = $approvedStagePath
       ExpectedCommit = $reviewedCommit
       ExpectedVersion = $reviewedVersion
       ExpectedInstallerSHA256 = $reviewedInstallerDigest
       ExpectedManifestSHA256 = $reviewedManifestDigest
   }
   .\scripts\test-windows-package-startup.ps1 @candidate -Phase Staging -ApprovedOfflineVM
   ```

2. **Installed:** only if staging passed and a clean, per-user install has been approved separately, install interactively in the disposable VM. Leave “open Lumière” unchecked. Keep the original stage intact. Then run:

   ```powershell
   .\scripts\test-windows-package-startup.ps1 @candidate -Phase Installed -ApprovedOfflineVM
   ```

   The target is the installer's fixed per-user QA directory, not an arbitrary supplied executable. The runner compares every installed payload member (including its manifest) to the independently verified reference, and permits only the two expected uninstaller files as extras. Those extras are not executed or authenticated by the probe. Any other member, junction, missing or different file is a failure; investigate instead of bypassing validation.

Both phases re-run the existing read-only candidate verifier first. The runner then starts only the approved target with `--qa-self-test`, a restricted process environment and redirected standard handles. The native mode exits before DPI, the single-instance mutex, settings or session creation. It reads the local manifest, verifies the *loaded* SwiftCore and Foundation DLL paths against the image directory, intersects two invented rectangles, and round-trips four invented PCM bytes through the app's Core and Foundation types. No screenshots, samples, windows, keyboard/mouse actions, providers or models are used. The output echoes **manifest** version/revision, not an independently measured Git SHA; executable and DLL identity come from the separate hash gate.

Pass only if the child exits in time with code 0 **and** returns the complete, matching structured receipt. The default process deadline is 15 seconds (`-TimeoutSeconds` accepts 1–60); a stuck direct child is killed and waited for. Loader errors can occur before any Swift runs. Missing/malformed, duplicate, inconsistent or oversized output, mismatched manifest identity, timeout or inability to start is failure. If shutdown is unconfirmed or peers/descendants persist, reject the run and discard the VM. Do not infer ordinary first launch, voice, privacy, installer extraction, signing, or production fitness from a pass. Record each phase's receipt/exit and separate external observations. Normal first-launch UI and uninstallation remain separate authorised tests.

## Development regression (no package, no install)

Run `scripts/tests/lumiere-package-startup.Tests.ps1` on Windows with the local .NET Framework 4 compiler. It creates a private throwaway test directory, validates only invented payload bytes, omits an invented DLL in negative cases, and starts a tiny local fixture process to exercise redirection, size limits, timeout and exit handling. It never removes or replaces a DLL from an actual stage/installation. It does not claim that Windows loaded Lumière; that requires the two VM phases above.
