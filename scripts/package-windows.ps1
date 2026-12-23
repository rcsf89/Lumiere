# Prepare a local UNSIGNED Lumière test candidate. This is not a release/signing pipeline.
# A new, private-to-this-run staging tree is used. No existing directory is ever deleted.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidatePattern('^[0-9]{1,5}\.[0-9]{1,5}\.[0-9]{1,5}(?:-[a-zA-Z0-9.-]{1,32})?$')][string]$Version,
    [Parameter(Mandatory)][ValidatePattern('^(?:[0-9a-f]{40}|[0-9a-f]{64})$')][string]$ExpectedCommit
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or -not [Environment]::Is64BitProcess) {
    throw 'Packaging requires a 64-bit Windows process.'
}
$RepoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
# Check every existing path component, not just the leaf. Reparse points include junctions.
# The build workspace, toolchain installations and builder account must be trusted.
function Assert-PlainPath([string]$Path) {
    $abs = [IO.Path]::GetFullPath($Path)
    if ($abs -notmatch '^[A-Za-z]:\\') { throw "Local drive required: $abs" }
    $item = Get-Item -LiteralPath $abs -Force -ErrorAction Stop
    if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw "Reparse point not permitted: $abs" }
    $parent = [IO.Directory]::GetParent($abs)
    if ($null -ne $parent) { Assert-PlainPath $parent.FullName }
}
function Ensure-PlainChild([string]$ParentPath, [string]$Name, [switch]$Fresh) {
    Assert-PlainPath $ParentPath
    if ($Name -notmatch '^(?:\.build|[A-Za-z0-9_-]+)$') { throw 'Invalid working directory name.' }
    $path = Join-Path $ParentPath $Name
    if ($Fresh -or -not [IO.Directory]::Exists($path)) {
        # No -Force: never reuse an existing run, even on a name collision.
        $null = New-Item -Path $path -ItemType Directory -ErrorAction Stop
    }
    Assert-PlainPath $path
    if (-not (Get-Item -LiteralPath $path -Force).PSIsContainer) { throw "Not a directory: $path" }
    return $path
}
function Require-PlainFile([string]$Path) {
    Assert-PlainPath $Path
    if ((Get-Item -LiteralPath $Path -Force).PSIsContainer) { throw "Not a file: $Path" }
}
# The manifest must not claim the approved commit while compiling local edits or
# untracked/ignored Swift files. Git reads must use the reviewed build image;
# disable an automatic file-system monitor hook for these status checks.
function Assert-ApprovedSource {
    $head = ((& $script:GitExe -C $RepoRoot -c core.fsmonitor=false rev-parse --verify HEAD) -join '').Trim()
    if ($LASTEXITCODE -ne 0 -or $head -ne $ExpectedCommit.ToLowerInvariant()) {
        throw 'Checkout HEAD does not match the explicitly approved source revision.'
    }
    $lines = @(& $script:GitExe -C $RepoRoot -c core.fsmonitor=false -c core.untrackedCache=false status --porcelain=v1 --untracked-files=all --ignored=matching --ignore-submodules=none)
    if ($LASTEXITCODE -ne 0) { throw 'Cannot verify source cleanliness.' }
    foreach ($line in $lines) {
        # Only the generated, already isolated build directory may exist outside Git.
        # Do not log filenames: an unexpected file could have a private name.
        if ($line -notmatch '^!! \.build(?:/|$)') { throw 'Modified, untracked or unexpected ignored source file. Start from the approved clean checkout.' }
    }
}
function Find-VSRoot {
    foreach ($base in @(${env:ProgramFiles(x86)}, $env:ProgramFiles)) {
        foreach ($edition in @('BuildTools','Community','Professional','Enterprise')) {
            $root = Join-Path $base "Microsoft Visual Studio\2022\$edition"
            if ([IO.File]::Exists((Join-Path $root 'VC\Auxiliary\Build\vcvars64.bat'))) { return $root }
        }
    }
    throw 'Visual Studio 2022 C++ tools not found.'
}
function Find-SingleDirectory([string]$Root, [string]$Suffix, [string]$Evidence) {
    Assert-PlainPath $Root
    $matches = @(foreach ($ver in Get-ChildItem -LiteralPath $Root -Directory) {
        $path = Join-Path $ver.FullName $Suffix
        if ([IO.File]::Exists((Join-Path $path $Evidence))) { $path }
    })
    if ($matches.Count -ne 1) { throw "Expected one compatible toolset below $Root; found $($matches.Count). Use a clean, pinned build image." }
    Assert-PlainPath $matches[0]
    return $matches[0]
}
function Find-ISCC {
    foreach ($base in @(${env:ProgramFiles(x86)}, $env:ProgramFiles, (Join-Path $env:LOCALAPPDATA 'Programs'))) {
        $exe = Join-Path $base 'Inno Setup 6\ISCC.exe'
        if ([IO.File]::Exists($exe)) { Require-PlainFile $exe; return $exe }
    }
    throw 'Inno Setup 6 not found; no software has been downloaded.'
}
function Read-Imports([string]$Binary) {
    $lines = @(& $script:Dumpbin /nologo /dependents $Binary)
    if ($LASTEXITCODE -ne 0) { throw "Could not read imports: $Binary" }
    foreach ($line in $lines) {
        if ($line -match '^\s+([A-Za-z0-9][A-Za-z0-9_.+-]*\.[A-Za-z][A-Za-z0-9]*)\s*$') {
            # PE import names need not end in DLL (for instance WINSPOOL.DRV).
            $Matches[1]
        } elseif ($line -match '(?i)\.(?:dll|drv|ocx|exe|sys)\s*$' -and $line -notmatch '^\s*Dump of file ') {
            throw 'Unrecognised DLL import format; refusing to ignore it.'
        }
    }
}

# Select explicit trusted directories before building; do not resolve DLLs from the current directory or PATH.
Assert-PlainPath $RepoRoot
# The upstream compiler wrapper is a .cmd file. Reject expansion/control characters in
# the checkout's name rather than relying on quoting across PowerShell and cmd.exe.
if ($RepoRoot -match '[%!"&|<>^]' -or $RepoRoot.Contains("`r") -or $RepoRoot.Contains("`n")) { throw 'Unsupported characters in the checkout path.' }
$script:GitExe = (Get-Command git.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
Require-PlainFile $script:GitExe
Assert-ApprovedSource
$build = Ensure-PlainChild $RepoRoot '.build'
$dist = Ensure-PlainChild $build 'lumiere-dist'
$run = Ensure-PlainChild $dist ('run-' + [guid]::NewGuid().ToString('N')) -Fresh
$stage = Ensure-PlainChild $run 'stage' -Fresh
$out = Ensure-PlainChild $run 'out' -Fresh
$scratch = Ensure-PlainChild $run 'swiftpm' -Fresh
$vs = Find-VSRoot
$toolDir = Find-SingleDirectory (Join-Path $vs 'VC\Tools\MSVC') 'bin\Hostx64\x64' 'dumpbin.exe'
$script:Dumpbin = Join-Path $toolDir 'dumpbin.exe'
Require-PlainFile $script:Dumpbin
$runtime = Find-SingleDirectory (Join-Path $env:LOCALAPPDATA 'Programs\Swift\Runtimes') 'usr\bin' 'Foundation.dll'
$crtRoot = Join-Path $vs 'VC\Redist\MSVC'
Assert-PlainPath $crtRoot
$crt = @(Get-ChildItem -LiteralPath $crtRoot -Directory | ForEach-Object {
    $dir = Join-Path $_.FullName 'x64'
    if ([IO.Directory]::Exists($dir)) {
        Assert-PlainPath $dir
        Get-ChildItem -LiteralPath $dir -Directory | Where-Object { $_.Name -match '^Microsoft\.VC\d+\.CRT$' } | ForEach-Object { $_.FullName }
    }
})
if ($crt.Count -ne 1) { throw 'Expected exactly one x64 VC runtime set in the clean build image.' }
Assert-PlainPath $crt[0]
$iscc = Find-ISCC
$scriptPath = Join-Path $RepoRoot 'scripts\build-windows.cmd'
$iss = Join-Path $RepoRoot 'scripts\installer.iss'
Require-PlainFile $scriptPath
Require-PlainFile $iss
Assert-ApprovedSource
$commit = $ExpectedCommit.ToLowerInvariant()
& $scriptPath build --scratch-path $scratch --build-system native -c release --product VersaillesWinApp -Xlinker /SUBSYSTEM:WINDOWS -Xlinker /ENTRY:mainCRTStartup
if ($LASTEXITCODE -ne 0) { throw 'Build failed; no installer was prepared.' }
Assert-ApprovedSource
$exe = Join-Path $scratch 'x86_64-unknown-windows-msvc\release\VersaillesWinApp.exe'
Require-PlainFile $exe
# Read PE fields directly, independent of dumpbin's display language: x64, PE32+, Windows GUI.
$reader = [IO.BinaryReader]::new([IO.File]::OpenRead($exe))
try {
    if ($reader.ReadUInt16() -ne 0x5a4d) { throw 'Invalid DOS header.' }
    $reader.BaseStream.Position = 0x3c
    $pe = $reader.ReadInt32()
    if ($pe -lt 64 -or [long]$pe + 94 -gt $reader.BaseStream.Length) { throw 'Invalid PE offset.' }
    $reader.BaseStream.Position = $pe
    if ($reader.ReadUInt32() -ne 0x4550 -or $reader.ReadUInt16() -ne 0x8664) { throw 'Expected x64 PE.' }
    $reader.BaseStream.Position = $pe + 24
    if ($reader.ReadUInt16() -ne 0x20b) { throw 'Expected PE32+.' }
    $reader.BaseStream.Position = $pe + 24 + 68
    if ($reader.ReadUInt16() -ne 2) { throw 'Expected GUI subsystem.' }
} finally { $reader.Dispose() }

$files = [Collections.Generic.List[string]]::new()
function Stage-File([string]$Path, [string]$Name) {
    if ($Name -notmatch '^[A-Za-z0-9][A-Za-z0-9_.+-]+$') { throw 'Invalid payload file name.' }
    Require-PlainFile $Path
    Assert-PlainPath $stage
    [IO.File]::Copy($Path,(Join-Path $stage $Name),$false)
    $files.Add($Name)
}
Stage-File $exe 'Lumiere.exe'
Stage-File (Join-Path $RepoRoot 'Resources\AppIcon\AppIcon.ico') 'AppIcon.ico'
Stage-File (Join-Path $RepoRoot 'LICENSE') 'LICENSE'
Stage-File (Join-Path $RepoRoot 'NOTICE') 'NOTICE'

# Deliberately conservative. Extend only after identifying a missing Windows component.
$osDlls = @('advapi32','authz','avrt','bcrypt','cabinet','cfgmgr32','combase','comctl32','comdlg32','credui',
 'crypt32','cryptbase','cryptui','d2d1','d3d11','dcomp','dbghelp','dnsapi','dsound','dwmapi','dwrite','dxgi','dxva2',
 'gdi32','gdiplus','hid','imm32','iphlpapi','kernel32','kernelbase','ksuser','mf','mfplat','mfreadwrite','mfuuid',
 'mmdevapi','mpr','msacm32','msimg32','msvcrt','ncrypt','netapi32','normaliz','ntdll','ole32','oleacc','oleaut32',
 'powrprof','propsys','psapi','rpcrt4','runtimeobject','secur32','setupapi','shcore','shell32','shlwapi','sspicli',
 'ucrtbase','uiautomationcore','urlmon','user32','userenv','usp10','uxtheme','version','windowscodecs',
 'winhttp','wininet','winmm','winnsi','winspool','winsqlite3','wintrust','wlanapi','ws2_32','wsock32','wtsapi32')
# The Microsoft CRT is binary compatible across the v14 toolsets when the
# redistributable is at least as new as the toolchain that built the binary.
# Swift 6.4.4 and VS 2022 can contain different genuine copies. Select one
# coherent official x64 VS redistributable set; never mix CRT families or
# relax conflict checks for arbitrary DLLs.
$crtNames = @('concrt140.dll','msvcp140.dll','msvcp140_1.dll','msvcp140_2.dll',
 'msvcp140_atomic_wait.dll','msvcp140_codecvt_ids.dll','vcruntime140.dll',
 'vcruntime140_1.dll','vcruntime140_threads.dll')
function Get-ValidatedCrtVersion([string]$Path) {
    Require-PlainFile $Path
    $signature = Get-AuthenticodeSignature -LiteralPath $Path
    if ($signature.Status -ne 'Valid' -or $null -eq $signature.SignerCertificate -or
        $signature.SignerCertificate.Subject -notmatch '(?:^|, )O=Microsoft Corporation(?:,|$)') {
        throw 'Expected a valid Microsoft signature for the VC runtime.'
    }
    $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($Path))
    try {
        if ($reader.ReadUInt16() -ne 0x5a4d) { throw 'Invalid VC runtime DOS header.' }
        $reader.BaseStream.Position = 0x3c
        $offset = $reader.ReadInt32()
        if ($offset -lt 64 -or $offset -gt ($reader.BaseStream.Length - 24)) { throw 'Invalid VC runtime PE offset.' }
        $reader.BaseStream.Position = $offset
        if ($reader.ReadUInt32() -ne 0x00004550 -or $reader.ReadUInt16() -ne 0x8664) { throw 'VC runtime must be x64.' }
    } finally { $reader.Dispose() }
    $version = (Get-Item -LiteralPath $Path).VersionInfo
    if ($version.FileMajorPart -ne 14) { throw 'Expected Microsoft VC runtime v14.' }
    return [version]::new($version.FileMajorPart,$version.FileMinorPart,$version.FileBuildPart,$version.FilePrivatePart)
}
$canonicalCrtVersion = Get-ValidatedCrtVersion (Join-Path $crt[0] 'msvcp140.dll')
$seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
$queue = [Collections.Generic.Queue[string]]::new()
$queue.Enqueue($exe)
while ($queue.Count) {
    $binary = $queue.Dequeue()
    $imports = @(Read-Imports $binary)
    if ($binary -eq $exe -and $imports.Count -eq 0) { throw 'No executable imports recognised.' }
    foreach ($dll in $imports) {
        if (-not $seen.Add($dll)) { continue }
        if ($dll -match '^(?:api|ext)-ms-win-[a-z0-9-]+-l\d+-\d+-\d+\.dll$') { continue } # OS API contract
        if ($dll -eq 'winspool.drv' -or ($dll -match '\.dll$' -and $osDlls -contains [IO.Path]::GetFileNameWithoutExtension($dll))) {
            Require-PlainFile (Join-Path ([Environment]::SystemDirectory) $dll)
            continue
        }
        if ($dll -notmatch '\.dll$') { throw "Unrecognised non-system import: $dll." }
        $candidates = @(foreach ($dir in @($runtime,$crt[0])) {
            $candidate = Join-Path $dir $dll
            if ([IO.File]::Exists($candidate)) { $candidate }
        })
        if ($candidates.Count -eq 0) { throw "Unresolved import: $dll; no installer was prepared." }
        $selected = $candidates[0]
        if ($crtNames -contains $dll) {
            $selected = Join-Path $crt[0] $dll
            if (-not [IO.File]::Exists($selected)) { throw "Missing canonical VC runtime member: $dll." }
            $selectedVersion = Get-ValidatedCrtVersion $selected
            if ($selectedVersion -ne $canonicalCrtVersion) { throw "Mixed VC runtime versions: $dll." }
            $swiftCandidate = Join-Path $runtime $dll
            if ([IO.File]::Exists($swiftCandidate)) {
                $swiftVersion = Get-ValidatedCrtVersion $swiftCandidate
                if ($selectedVersion -lt $swiftVersion) { throw "VC runtime older than Swift dependency: $dll." }
            }
        } elseif ($candidates.Count -gt 1) {
            $hashes = @(foreach ($candidate in $candidates) {
                Require-PlainFile $candidate
                (Get-FileHash -LiteralPath $candidate -Algorithm SHA256).Hash
            })
            if (@($hashes | Select-Object -Unique).Count -ne 1) { throw "Conflicting versions of $dll." }
        }
        Stage-File $selected $dll
        $queue.Enqueue($selected)
    }
}
$rows = @(foreach ($name in ($files | Sort-Object)) {
    $p = Join-Path $stage $name
    [ordered]@{ name=$name; bytes=(Get-Item -LiteralPath $p).Length; sha256=(Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant() }
})
$manifest = [ordered]@{ schemaVersion=1; product='Lumière'; version=$Version; sourceHead=$commit; architecture='x64'; channel='unsigned-development'; payload=$rows }
$utf8 = [Text.UTF8Encoding]::new($true)
[IO.File]::WriteAllText((Join-Path $stage 'payload-manifest.json'), ($manifest | ConvertTo-Json -Depth 5), $utf8)
$files.Add('payload-manifest.json')
# Use an explicit allowlist at packaging time: no wildcards and no recursive directory inclusion.
$issLines = @(foreach ($name in ($files | Sort-Object)) { 'Source: "{#StageDir}\' + $name + '"; DestDir: "{app}"; Flags: ignoreversion' })
$include = Join-Path $run 'payload.iss'
[IO.File]::WriteAllLines($include,[string[]]$issLines,$utf8)
Assert-ApprovedSource
& $iscc "/DMyAppVersion=$Version" "/DStageDir=$stage" "/DOutDir=$out" "/DPayloadInclude=$include" "/DRepoRoot=$RepoRoot" $iss
if ($LASTEXITCODE -ne 0) { throw 'Installer compilation failed.' }
Assert-ApprovedSource
$baseName = "Lumiere-Setup-$Version-x64-unsigned-dev.exe"
$installer = Join-Path $out $baseName
Require-PlainFile $installer
$digest = (Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash.ToLowerInvariant()
[IO.File]::WriteAllText("$installer.sha256",("$digest  $baseName" + [Environment]::NewLine),[Text.Encoding]::ASCII)
Write-Host "Local unsigned test candidate: $installer"
Write-Host 'The checksum does not authenticate the publisher. NOT FOR DISTRIBUTION.'
