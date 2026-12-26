# Optional operator-run diagnostic. Never invoked by the packager or verifier.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Staging','Installed')][string]$Phase,
    [Parameter(Mandatory)][string]$Installer,
    [Parameter(Mandatory)][string]$StageDirectory,
    [Parameter(Mandatory)][ValidatePattern('^(?:[0-9a-f]{40}|[0-9a-f]{64})$')][string]$ExpectedCommit,
    [Parameter(Mandatory)][ValidatePattern('^[0-9]{1,5}\.[0-9]{1,5}\.[0-9]{1,5}(?:-[a-zA-Z0-9.-]{1,32})?$')][string]$ExpectedVersion,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{64}$')][string]$ExpectedInstallerSHA256,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{64}$')][string]$ExpectedManifestSHA256,
    [ValidateRange(1,60)][int]$TimeoutSeconds = 15,
    [switch]$ApprovedOfflineVM
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if (-not $ApprovedOfflineVM -or [Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or -not [Environment]::Is64BitProcess) {
    throw 'Only run with explicit approval inside a disposable, offline, x64 Windows QA VM.'
}
. (Join-Path $PSScriptRoot 'package-probe-functions.ps1')
$stage = Get-PlainProbeItem $StageDirectory
$setup = Get-PlainProbeItem $Installer
if (-not $stage.PSIsContainer -or $setup.PSIsContainer) { throw 'Expected an installer file and stage directory.' }
$installDir = [IO.Path]::GetFullPath((Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'Programs\Lumiere-QA'))
if ($stage.FullName.TrimEnd('\') -ieq $installDir -or $stage.FullName.StartsWith($installDir+'\',[StringComparison]::OrdinalIgnoreCase) -or
    $installDir.StartsWith($stage.FullName.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase)) { throw 'Keep the reference stage and installation separate.' }
& (Join-Path $PSScriptRoot 'verify-windows-candidate.ps1') -Installer $setup.FullName -StageDirectory $stage.FullName -ExpectedCommit $ExpectedCommit -ExpectedInstallerSHA256 $ExpectedInstallerSHA256 -ExpectedManifestSHA256 $ExpectedManifestSHA256
$manifest = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $stage.FullName 'payload-manifest.json') | ConvertFrom-Json
if ($manifest.version -cne $ExpectedVersion) { throw 'Version does not match the independent expectation.' }
$target = $stage.FullName
if ($Phase -eq 'Installed') { Assert-ProbeInstalledCopy $stage.FullName $installDir; $target = $installDir }
$exe = Get-PlainProbeItem (Join-Path $target 'Lumiere.exe')
$result = Invoke-PackageProbeProcess $exe.FullName $TimeoutSeconds
$receipt = Assert-ProbeResult $false $result.ExitCode $result.Report $ExpectedVersion $ExpectedCommit
[ordered]@{ phase=$Phase; version=$receipt.version; revision=$receipt.revision; exitCode=$receipt.exitCode; checks=$receipt.checks } | ConvertTo-Json -Depth 4 -Compress
