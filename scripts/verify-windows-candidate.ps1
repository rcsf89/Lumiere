# Local read-only QA evidence check. Never installs/runs files or invokes tooling
# from the candidate. The independent expected hashes are inputs, not evidence
# taken from the adjacent .sha256 file. Authenticode inspection is opt-in and
# requires an already offline, trusted verification VM (enforced externally).
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Installer,
    [Parameter(Mandatory)][string]$StageDirectory,
    [Parameter(Mandatory)][ValidatePattern('^(?:[0-9a-f]{40}|[0-9a-f]{64})$')][string]$ExpectedCommit,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{64}$')][string]$ExpectedInstallerSHA256,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{64}$')][string]$ExpectedManifestSHA256,
    [switch]$InspectAuthenticode
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) { throw 'Windows verification environment required.' }

function Resolve-PlainPath([string]$Path) {
    $absolute = [IO.Path]::GetFullPath($Path)
    if ($absolute -notmatch '^[A-Za-z]:\\') { throw 'Only local drive paths are accepted.' }
    $item = Get-Item -LiteralPath $absolute -Force
    if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Links and junctions are not accepted.' }
    $parent = [IO.Directory]::GetParent($absolute)
    if ($null -ne $parent) { $null = Resolve-PlainPath $parent.FullName }
    return $item
}
function Require-Hash([IO.FileInfo]$File, [string]$Expected) {
    if ((Get-FileHash -LiteralPath $File.FullName -Algorithm SHA256).Hash -ine $Expected) {
        throw 'File SHA-256 does not match the independent expectation.'
    }
}

$setup = Resolve-PlainPath $Installer
$stage = Resolve-PlainPath $StageDirectory
if ($setup.PSIsContainer -or -not $stage.PSIsContainer) { throw 'Expected an installer file and stage directory.' }
Require-Hash $setup $ExpectedInstallerSHA256
$manifestFile = Resolve-PlainPath (Join-Path $stage.FullName 'payload-manifest.json')
if ($manifestFile.PSIsContainer -or $manifestFile.Length -gt 1MB) { throw 'Invalid payload manifest.' }
Require-Hash $manifestFile $ExpectedManifestSHA256
# Read data only after validating the independent digest. No path, expression or
# command from JSON is executed.
$m = Get-Content -LiteralPath $manifestFile.FullName -Raw | ConvertFrom-Json
if ($m.schemaVersion -ne 1 -or $m.architecture -ne 'x64' -or
    $m.channel -ne 'unsigned-development' -or $m.sourceHead -ine $ExpectedCommit -or
    $m.version -notmatch '^[0-9]{1,5}\.[0-9]{1,5}\.[0-9]{1,5}(?:-[a-zA-Z0-9.-]{1,32})?$') { throw 'Manifest does not describe the approved QA candidate.' }
if ($setup.Name -cne "Lumiere-Setup-$($m.version)-x64-unsigned-dev.exe") { throw 'Installer name/version does not match the unsigned QA manifest.' }
if (@($m.payload).Count -lt 4 -or @($m.payload).Count -gt 512) { throw 'Unexpected payload count.' }
$expected = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($entry in $m.payload) {
    $name = $entry.name
    if ($name -isnot [string] -or $name -notmatch '^(?:Lumiere\.exe|AppIcon\.ico|LICENSE|LICENSE-MIT|LICENSING\.md|NOTICE|[A-Za-z0-9][A-Za-z0-9_.+-]+\.dll|_FoundationICU\.dll)$' -or
        $entry.sha256 -isnot [string] -or $entry.sha256 -notmatch '^[0-9a-f]{64}$' -or
        -not $expected.Add($name)) { throw 'Malformed, unapproved or duplicate payload file.' }
    if ($entry.bytes -isnot [int] -and $entry.bytes -isnot [long]) { throw 'Invalid payload size.' }
    $f = Resolve-PlainPath (Join-Path $stage.FullName $name)
    if ($f.PSIsContainer -or $entry.bytes -lt 0 -or $f.Length -ne $entry.bytes) { throw 'Payload type or size mismatch.' }
    Require-Hash $f $entry.sha256
}
foreach ($name in @('Lumiere.exe','swiftCore.dll','Foundation.dll','_FoundationICU.dll','AppIcon.ico','LICENSE','LICENSE-MIT','LICENSING.md','NOTICE')) {
    if (-not $expected.Contains($name)) { throw 'Missing required payload file.' }
}
$null = $expected.Add('payload-manifest.json')
foreach ($item in Get-ChildItem -LiteralPath $stage.FullName -Force) {
    if ($item.PSIsContainer -or -not $expected.Remove($item.Name)) { throw 'Unexpected staged item.' }
}
if ($expected.Count) { throw 'Missing staged file.' }
Write-Host 'Independent QA installer/manifest hashes and all staged payload entries verified.'
Write-Host 'This does NOT verify extraction from the installer or authenticate a publisher.'
Write-Host 'Project licence files are required; third-party runtime redistribution rights and notices are not verified.'

if ($InspectAuthenticode) {
    # Never call SignTool/installer or import certificates. Verification may need
    # certificate-chain/revocation data. Never reconnect the VM or relax policy
    # to obtain it. This diagnostic is not the signature gate for publication.
    $exe = Resolve-PlainPath (Join-Path $stage.FullName 'Lumiere.exe')
    foreach ($file in @($setup,$exe)) {
        $sig = Get-AuthenticodeSignature -LiteralPath $file.FullName
        Write-Host ("Authenticode {0}: {1}" -f $file.Name,$sig.Status)
        if ($sig.Status -ne 'NotSigned') { throw 'Unexpected signature status in an unsigned QA candidate. Review independently.' }
    }
}
Write-Host 'UNSIGNED DEVELOPMENT ONLY. No publisher trust or release approval has been established.'
