# Future G1 read-only guard, only on the separately approved disconnected QA guest.
# No subprocess, compiler/version invocation, installer, download, configuration
# mutation or project execution. A successful check is not authorization or trust.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ReviewedManifest,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{64}$')][string]$ExpectedManifestSHA256,
    [Parameter(Mandatory)][ValidatePattern('^(?:[0-9a-f]{40}|[0-9a-f]{64})$')][string]$ExpectedCommit,
    [Parameter(Mandatory)][string]$MediaDirectory
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or -not [Environment]::Is64BitProcess) {
    throw 'G1 preflight needs the 64-bit Windows QA guest.'
}
function Assert-PlainPath([string]$Path) {
    $abs = [IO.Path]::GetFullPath($Path)
    if ($abs -notmatch '^[A-Za-z]:\\' -or [IO.DriveInfo]::new([IO.Path]::GetPathRoot($abs)).DriveType -ne [IO.DriveType]::Fixed) {
        throw 'Preflight inputs must be on a fixed local drive.'
    }
    $item = Get-Item -LiteralPath $abs -Force
    if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Preflight does not accept links or junctions.' }
    $parent = [IO.Directory]::GetParent($abs)
    if ($null -ne $parent) { $null = Assert-PlainPath $parent.FullName }
    return $item
}
function Require-File([string]$Path) {
    $p = Assert-PlainPath $Path
    if ($p.PSIsContainer) { throw 'Expected an ordinary file.' }
    return $p
}
function Has-Evidence([object]$Value) {
    return ($Value -is [string] -and -not [string]::IsNullOrWhiteSpace($Value) -and
        $Value.Trim() -notmatch '^(?:n[aã]o confirmado|por confirmar|pendente|unknown|unconfirmed|n/a)$')
}
function Check-Hash([IO.FileInfo]$File, [object]$Expected, [string]$ID) {
    if ($Expected -isnot [string] -or $Expected -notmatch '^[0-9a-f]{64}$' -or $Expected -match '^0{64}$') {
        throw "Unconfirmed expected SHA-256: $ID"
    }
    if ((Get-FileHash -LiteralPath $File.FullName -Algorithm SHA256).Hash -ine $Expected) {
        throw "SHA-256 mismatch: $ID"
    }
}
function Choose-One([string[]]$Paths, [string]$ID) {
    $matches = @($Paths | Where-Object { [IO.Directory]::Exists($_) } | Sort-Object -Unique)
    if ($matches.Count -ne 1) { throw "Missing or ambiguous tool installation: $ID" }
    return (Assert-PlainPath $matches[0]).FullName
}
function Choose-OneVersion([string]$Root, [string]$Evidence, [string]$ID) {
    $dir = Assert-PlainPath $Root
    if (-not $dir.PSIsContainer) { throw "Missing tool component root: $ID" }
    $choices = @(foreach ($child in Get-ChildItem -LiteralPath $dir.FullName -Directory -Force) {
        $p = Join-Path $child.FullName $Evidence
        if ([IO.File]::Exists($p) -or [IO.Directory]::Exists($p)) { $child.FullName }
    })
    return (Choose-One $choices $ID)
}
function Check-FolderPin([string]$Path, [string]$Pin, [string]$ID) {
    if ($Pin -notmatch '^[A-Za-z0-9][A-Za-z0-9._+ -]{0,80}$' -or (Split-Path -Leaf $Path) -cne $Pin) {
        throw "Unconfirmed or changed tool directory version: $ID"
    }
}

# Stop on a physical host or unexpected guest type; this is a conservative
# accidental-use guard, not attestation of the hypervisor.
$guest = Get-CimInstance -ClassName Win32_ComputerSystem
if ($guest.Model -notin @('Virtual Machine','VMware Virtual Platform')) { throw 'Recognised Hyper-V/VMware QA guest required.' }
$cpu = @(Get-CimInstance -ClassName Win32_Processor)
if ($cpu.Count -eq 0 -or @($cpu | Where-Object { $_.Architecture -ne 9 }).Count) { throw 'x64 guest architecture required.' }
function Assert-NoExternalNetwork {
    # Query only local state. Never try to connect or resolve a host as a test.
    if (@(Get-NetAdapter -IncludeHidden | Where-Object { $_.Status -eq 'Up' }).Count) { throw 'An active network adapter was detected.' }
    if (@(Get-NetRoute | Where-Object { $_.DestinationPrefix -in @('0.0.0.0/0','::/0') }).Count) { throw 'Default network route detected.' }
    foreach ($address in Get-NetIPAddress) {
        if (-not [Net.IPAddress]::IsLoopback([Net.IPAddress]::Parse($address.IPAddress))) { throw 'Non-loopback address detected.' }
    }
}
Assert-NoExternalNetwork
$manifest = Require-File $ReviewedManifest
if ($manifest.Length -gt 1MB) { throw 'Review manifest exceeds limit.' }
Check-Hash $manifest $ExpectedManifestSHA256 'reviewed-manifest'
$m = Get-Content -LiteralPath $manifest.FullName -Raw | ConvertFrom-Json
if ($m.schemaVersion -ne 1 -or $m.reviewed -isnot [bool] -or -not $m.reviewed -or
    $m.approvedCommit -ine $ExpectedCommit -or $m.voiceProfile -cne 'default-no-whisper' -or
    -not (Has-Evidence $m.isolationEvidence) -or -not (Has-Evidence $m.pythonEvidence)) {
    throw 'G1 approval evidence, revision or default voice profile is incomplete.'
}
if ($m.pythonDecision -cne 'not-required-for-reviewed-g1') {
    throw 'Python dependency compatibility must be resolved separately; this preflight covers a reviewed G1 without it.'
}
$os = Get-CimInstance -ClassName Win32_OperatingSystem
if ($m.guestBuild -notmatch '^10\.0\.\d+$' -or $os.Version -ne $m.guestBuild) { throw 'Guest version differs from the reviewed image.' }
$root = (Assert-PlainPath ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..')))).FullName
# Require detached HEAD in an ordinary fresh clone. The pack step separately
# uses Git for full cleanliness checks, which this no-subprocess check cannot prove.
$head = Require-File (Join-Path $root '.git\HEAD')
if ((Get-Content -LiteralPath $head.FullName -Raw).Trim() -ine $ExpectedCommit) { throw 'Prepare a detached clone at the approved SHA.' }
$pkg = Require-File (Join-Path $root 'Package.swift')
if ((Get-Content -LiteralPath $pkg.FullName -Raw) -match 'LUMIERE_WITH_REVIEWED_WHISPER|LUMIERE_WHISPER_') {
    throw 'Optional Whisper must not be enabled in the first G1.'
}
foreach ($name in @('CFLAGS','CXXFLAGS','CPPFLAGS','LDFLAGS','SWIFTFLAGS','SWIFT_EXEC','CC','CXX','SDKROOT','TOOLCHAINS',
                   'CL','_CL_','LINK','_LINK_','INCLUDE','LIB','LIBPATH','CMAKE_TOOLCHAIN_FILE')) {
    if (-not [string]::IsNullOrEmpty([Environment]::GetEnvironmentVariable($name))) { throw "Unexpected toolchain override: $name" }
}
$mediaRoot = Assert-PlainPath $MediaDirectory
if (-not $mediaRoot.PSIsContainer) { throw 'Media directory missing.' }
$expectedMedia = @('windows-iso','swift-installer','vs-bootstrapper','vs-layout-inventory','inno-installer','git-installer')
if (@($m.media).Count -ne $expectedMedia.Count) { throw 'Incomplete media inventory.' }
$seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($entry in $m.media) {
    if ($entry.id -notin $expectedMedia -or -not $seen.Add($entry.id) -or
        $entry.file -isnot [string] -or $entry.file -notmatch '^[A-Za-z0-9][A-Za-z0-9_.+-]+$' -or
        -not (Has-Evidence $entry.version) -or -not (Has-Evidence $entry.evidence) -or
        $entry.source -notmatch '^https://') { throw 'Media inventory contains missing, unapproved or duplicate entries.' }
    Check-Hash (Require-File (Join-Path $mediaRoot.FullName $entry.file)) $entry.sha256 $entry.id
}

# These discovery rules cover the actual local paths selected by the wrapper
# and packager; do not silently select the last version from an ambiguous tree.
$vsChoices = @(foreach ($base in @(${env:ProgramFiles(x86)},$env:ProgramFiles)) {
    foreach ($edition in @('BuildTools','Community','Enterprise','Professional')) {
        $candidate = Join-Path $base "Microsoft Visual Studio\2022\$edition"
        if ([IO.File]::Exists((Join-Path $candidate 'VC\Auxiliary\Build\vcvars64.bat'))) { $candidate }
    }
})
$vs = Choose-One $vsChoices 'visual-studio-2022'
$wrapperVS = @((Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\2022\BuildTools')) +
    @(foreach ($edition in @('Community','Enterprise','Professional','BuildTools')) { Join-Path $env:ProgramFiles "Microsoft Visual Studio\2022\$edition" })
if ($vs -notin $wrapperVS) { throw 'VS location is not selected by the existing build wrapper.' }
$msvc = Choose-OneVersion (Join-Path $vs 'VC\Tools\MSVC') 'bin\Hostx64\x64\dumpbin.exe' 'MSVC'
Check-FolderPin $msvc $m.selectedFolders.msvcToolset 'MSVC'
$crtRoot = Choose-OneVersion (Join-Path $vs 'VC\Redist\MSVC') 'x64' 'MSVC redist'
Check-FolderPin $crtRoot $m.selectedFolders.msvcRedist 'MSVC redist'
$crt = Choose-One @(Get-ChildItem -LiteralPath (Join-Path $crtRoot 'x64') -Directory | Where-Object { $_.Name -match '^Microsoft\.VC\d+\.CRT$' } | ForEach-Object FullName) 'VC CRT'
$swiftRoot = Join-Path $env:LOCALAPPDATA 'Programs\Swift'
$toolchain = Choose-OneVersion (Join-Path $swiftRoot 'Toolchains') 'usr\bin\swift.exe' 'Swift toolchain'
$runtime = Choose-OneVersion (Join-Path $swiftRoot 'Runtimes') 'usr\bin\Foundation.dll' 'Swift runtime'
$platform = Choose-OneVersion (Join-Path $swiftRoot 'Platforms') 'Windows.platform\Developer\SDKs\Windows.sdk' 'Swift platform'
Check-FolderPin $toolchain $m.selectedFolders.swiftToolchain 'Swift toolchain'
Check-FolderPin $runtime $m.selectedFolders.swiftRuntime 'Swift runtime'
Check-FolderPin $platform $m.selectedFolders.swiftPlatform 'Swift platform'
$null = Assert-PlainPath (Join-Path $platform 'Windows.platform\Developer\SDKs\Windows.sdk')
$windowsKits = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10'
$windowsLib = Choose-OneVersion (Join-Path $windowsKits 'Lib') 'um\x64\kernel32.lib' 'Windows SDK'
Check-FolderPin $windowsLib $m.selectedFolders.windowsSDK 'Windows SDK'
$windowsInclude = Join-Path (Join-Path $windowsKits 'Include') (Split-Path -Leaf $windowsLib)
# The local speech synthesis bridge uses these components from the same
# reviewed SDK. Full SDK provenance remains an external prerequisite.
$null = Require-File (Join-Path $windowsInclude 'cppwinrt\winrt\Windows.Media.SpeechSynthesis.h')
$null = Require-File (Join-Path $windowsLib 'um\x64\windowsapp.lib')
$inno = Choose-One @(foreach ($base in @(${env:ProgramFiles(x86)},$env:ProgramFiles,(Join-Path $env:LOCALAPPDATA 'Programs'))) {
    $candidate = Join-Path $base 'Inno Setup 6'
    if ([IO.File]::Exists((Join-Path $candidate 'ISCC.exe'))) { $candidate }
}) 'Inno Setup 6'
$git = (Get-Command git.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
$known = [ordered]@{
    'git' = $git
    'vcvars64' = (Join-Path $vs 'VC\Auxiliary\Build\vcvars64.bat')
    'cl' = (Join-Path $msvc 'bin\Hostx64\x64\cl.exe')
    'link' = (Join-Path $msvc 'bin\Hostx64\x64\link.exe')
    'dumpbin' = (Join-Path $msvc 'bin\Hostx64\x64\dumpbin.exe')
    'swift' = (Join-Path $toolchain 'usr\bin\swift.exe')
    'swiftc' = (Join-Path $toolchain 'usr\bin\swiftc.exe')
    'swift-foundation' = (Join-Path $runtime 'usr\bin\Foundation.dll')
    'msvc-crt' = (Join-Path $crt 'vcruntime140.dll')
    'windows-header' = (Join-Path $windowsInclude 'um\Windows.h')
    'sapi-header' = (Join-Path $windowsInclude 'um\sapi.h')
    'winsqlite-header' = (Join-Path $windowsInclude 'um\winsqlite\winsqlite3.h')
    'windows-lib' = (Join-Path $windowsLib 'um\x64\kernel32.lib')
    'ole32-lib' = (Join-Path $windowsLib 'um\x64\ole32.lib')
    'uuid-lib' = (Join-Path $windowsLib 'um\x64\uuid.lib')
    'winsqlite-lib' = (Join-Path $windowsLib 'um\x64\winsqlite3.lib')
    'uiautomation-lib' = (Join-Path $windowsLib 'um\x64\uiautomationcore.lib')
    'inno-iscc' = (Join-Path $inno 'ISCC.exe')
    'inno-default-language' = (Join-Path $inno 'Default.isl')
    'inno-pt-pt' = (Join-Path $inno 'Languages\Portuguese.isl')
}
if (@($m.installedPins).Count -ne $known.Count) { throw 'Incomplete installed-file pins.' }
$seen.Clear()
foreach ($pin in $m.installedPins) {
    if ($pin.id -isnot [string] -or -not $known.Contains($pin.id) -or -not $seen.Add($pin.id)) { throw 'Invalid installed-file pin.' }
    $file = Require-File $known[$pin.id]
    Check-Hash $file $pin.sha256 $pin.id
    if ($file.Extension -in @('.exe','.dll')) {
        # Read embedded metadata: this does NOT run the executable.
        $observed = [Diagnostics.FileVersionInfo]::GetVersionInfo($file.FullName).FileVersion
        if ([string]::IsNullOrWhiteSpace($observed)) { $observed = 'no-file-version' }
        if ($pin.fileVersion -isnot [string] -or $observed -cne $pin.fileVersion) { throw "File-version mismatch or unconfirmed: $($pin.id)" }
    }
}
Assert-NoExternalNetwork
Write-Host 'Read-only preflight completed for the reviewed G1 media, detached revision, tool sentinels and observed guest network.'
Write-Host 'Still required: external isolation/provenance checks, complete toolchain inventory, explicit build authorization and source cleanliness gate.'
