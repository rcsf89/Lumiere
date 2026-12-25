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
function Test-VS64SetupPresent([string]$Root) {
    return [IO.File]::Exists((Join-Path $Root 'VC\Auxiliary\Build\vcvars64.bat'))
}
function Find-VSRoot {
    # Keep the standalone build wrapper untouched. Reject ambiguous images rather
    # than letting build-windows.cmd and this packager apply different priorities.
    $found = [Collections.Generic.Dictionary[string,bool]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($base in @(${env:ProgramFiles(x86)}, $env:ProgramFiles)) {
        foreach ($edition in @('BuildTools','Community','Professional','Enterprise')) {
            $root = [IO.Path]::GetFullPath((Join-Path $base "Microsoft Visual Studio\2022\$edition"))
            if (!(Test-VS64SetupPresent $root)) { continue }
            # The wrapper probes all four editions in ProgramFiles, but only
            # BuildTools in ProgramFiles(x86). Never accept a packaging-only root.
            $eligible = $base -ieq $env:ProgramFiles -or $edition -eq 'BuildTools'
            $found[$root] = $eligible -or ($found.ContainsKey($root) -and $found[$root])
        }
    }
    if ($found.Count -ne 1) { throw 'Expected exactly one VS 2022 x64 setup in the clean packaging image.' }
    foreach ($entry in $found.GetEnumerator()) {
        if (!$entry.Value) { throw 'The sole VS 2022 installation is not supported by the build wrapper.' }
        Require-PlainFile (Join-Path $entry.Key 'VC\Auxiliary\Build\vcvars64.bat')
        return $entry.Key
    }
}
function Find-SingleSwiftMarker([string]$Root, [string]$RelativeMarker, [bool]$WantDirectory) {
    # Mirror the three local for /d + if exist probes in build-windows.cmd.
    # An absent Toolchains root must fail here, not fall back to PATH + SDKROOT.
    Assert-PlainPath $Root
    $matches = @(foreach ($ver in Get-ChildItem -LiteralPath $Root -Directory -Force -ErrorAction Stop) {
        Assert-PlainPath $ver.FullName
        $candidate = Join-Path $ver.FullName $RelativeMarker
        try { $item = Get-Item -LiteralPath $candidate -Force -ErrorAction Stop }
        catch [System.Management.Automation.ItemNotFoundException] { continue }
        # cmd's if exist is not a type check. Refuse impostors rather than
        # silently excluding a match the standalone wrapper could select.
        if ($item.PSIsContainer -ne $WantDirectory -or ($ver.Attributes -band
                ([IO.FileAttributes]::Hidden -bor [IO.FileAttributes]::System))) {
            throw 'Unexpected type or hidden/system Swift installation entry.'
        }
        Assert-PlainPath $item.FullName
        $item.FullName
    })
    if ($matches.Count -ne 1) { throw 'Expected exactly one local Swift match per compiler, SDK and runtime on the clean packaging image.' }
    return $matches[0]
}
function Get-PackagingSwiftRuntime([string]$SwiftRoot) {
    $null = Find-SingleSwiftMarker (Join-Path $SwiftRoot 'Toolchains') 'usr\bin\swift.exe' $false
    $null = Find-SingleSwiftMarker (Join-Path $SwiftRoot 'Platforms') 'Windows.platform\Developer\SDKs\Windows.sdk' $true
    $foundation = Find-SingleSwiftMarker (Join-Path $SwiftRoot 'Runtimes') 'usr\bin\Foundation.dll' $false
    return [IO.Path]::GetDirectoryName($foundation)
}
function Find-ISCC {
    foreach ($base in @(${env:ProgramFiles(x86)}, $env:ProgramFiles, (Join-Path $env:LOCALAPPDATA 'Programs'))) {
        $exe = Join-Path $base 'Inno Setup 6\ISCC.exe'
        if ([IO.File]::Exists($exe)) { Require-PlainFile $exe; return $exe }
    }
    throw 'Inno Setup 6 not found; no software has been downloaded.'
}
# Inspect a PE32+ image as data; never load it into the packaging process.
# Reference: https://learn.microsoft.com/windows/win32/debug/pe-format
# Only return dependency names after both the normal and delay-load tables pass.
function Read-Imports([string]$Binary) {
    Require-PlainFile $Binary
    $label = [IO.Path]::GetFileName($Binary)
    $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($Binary))
    try {
        $length = $reader.BaseStream.Length
        if ($length -lt 64 -or $reader.ReadUInt16() -ne 0x5a4d) { throw 'Invalid DOS header.' }
        $reader.BaseStream.Position = 0x3c
        [long]$pe = $reader.ReadUInt32()
        if ($pe -lt 64 -or $pe + 24 -gt $length) { throw 'Invalid PE offset.' }
        $reader.BaseStream.Position = $pe
        if ($reader.ReadUInt32() -ne 0x4550 -or $reader.ReadUInt16() -ne 0x8664) { throw 'Expected an x64 PE image.' }
        $count = $reader.ReadUInt16()
        $reader.BaseStream.Position = $pe + 20
        $optionalSize = $reader.ReadUInt16()
        $optional = $pe + 24
        $sectionsAt = $optional + $optionalSize
        if ($count -lt 1 -or $count -gt 96 -or $optionalSize -lt 112 -or $sectionsAt + 40 * $count -gt $length) {
            throw 'Invalid section or optional header size.'
        }
        $reader.BaseStream.Position = $optional
        if ($reader.ReadUInt16() -ne 0x20b) { throw 'Expected PE32+.' }
        $reader.BaseStream.Position = $optional + 60
        [long]$headerSize = $reader.ReadUInt32()
        if ($headerSize -lt $sectionsAt + 40 * $count -or $headerSize -gt $length) { throw 'Invalid SizeOfHeaders.' }
        $reader.BaseStream.Position = $optional + 108
        [long]$directories = $reader.ReadUInt32()
        if (112 + 8 * $directories -gt $optionalSize) { throw 'Data directories exceed the optional header.' }

        $sections = @(for ($n = 0; $n -lt $count; $n++) {
            $reader.BaseStream.Position = $sectionsAt + 40 * $n + 8
            [long]$vsize = $reader.ReadUInt32()
            [long]$va = $reader.ReadUInt32()
            [long]$rawSize = $reader.ReadUInt32()
            [long]$rawAt = $reader.ReadUInt32()
            if ($rawSize -gt 0 -and ($rawAt -lt $headerSize -or $rawAt + $rawSize -gt $length)) { throw 'Invalid section data bounds.' }
            [long]$used = [Math]::Max($vsize, $rawSize)
            if ($used -gt 0 -and ($va -lt $headerSize -or $va + $used -gt 4294967296)) { throw 'Invalid section address.' }
            [pscustomobject]@{ RVA=$va; Extent=$used; RawSize=$rawSize; RawAt=$rawAt }
        })
        # Refuse overlapping address ranges, even if a descriptor straddles the overlap.
        [long]$nextRva = $headerSize
        foreach ($s in ($sections | Sort-Object RVA)) {
            if (!$s.Extent) { continue }
            if ($s.RVA -lt $nextRva) { throw 'Ambiguous overlapping section addresses.' }
            $nextRva = $s.RVA + $s.Extent
        }
        function Resolve-ImportSpan([long]$Rva, [int]$Bytes) {
            if ($Rva -le 0 -or $Rva + $Bytes -gt 4294967296) { throw 'Invalid import address.' }
            if ($Rva + $Bytes -le $headerSize) { return $Rva }
            foreach ($s in $sections) {
                $delta = $Rva - $s.RVA
                if ($delta -ge 0 -and $delta + $Bytes -le $s.RawSize) { return ($s.RawAt + $delta) }
            }
            throw 'Import data is not backed by a file section.'
        }
        $names = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($dir in @(1,13)) {
            if ($dir -ge $directories) { continue }
            $reader.BaseStream.Position = $optional + 112 + 8 * $dir
            [long]$start = $reader.ReadUInt32()
            [long]$size = $reader.ReadUInt32()
            if ($start -eq 0 -and $size -eq 0) { continue }
            $stride = if ($dir -eq 1) { 20 } else { 32 }
            if ($start -eq 0 -or $size -lt $stride -or $start + $size -gt 4294967296) { throw "Invalid import directory $dir." }
            $terminated = $false
            for ($n = 0; $n -le 4096 -and ($n + 1) * $stride -le $size; $n++) {
                $addr = $start + $n * $stride
                $reader.BaseStream.Position = Resolve-ImportSpan $addr $stride
                $fields = @(for ($idx=0; $idx -lt $stride; $idx+=4) { $reader.ReadUInt32() })
                if (!($fields -ne 0)) { $terminated=$true; break }
                if ($dir -eq 13 -and $fields[0] -ne 1) { throw 'Unsupported delay-load attributes (an RVA-based descriptor is required).' }
                [long]$nameRva = if ($dir -eq 1) { $fields[3] } else { $fields[1] }
                $name = [Text.StringBuilder]::new(64)
                $ended = $false
                # Limit the scan to the current file-backed span, at most 256 bytes.
                $nameOffset = Resolve-ImportSpan $nameRva 1
                [long]$remaining = if ($nameRva -lt $headerSize) { $headerSize - $nameRva } else {
                    foreach ($s in $sections) {
                        $relative = $nameRva - $s.RVA
                        if ($relative -ge 0 -and $relative -lt $s.RawSize) { $s.RawSize - $relative; break }
                    }
                }
                $reader.BaseStream.Position = $nameOffset
                for ($i=0; $i -lt [Math]::Min([long]256, $remaining); $i++) {
                    $b = $reader.ReadByte()
                    if ($b -eq 0) { $ended=$true; break }
                    if ($b -lt 33 -or $b -gt 126) { throw "Non-ASCII/path-like import in directory $dir at descriptor $n." }
                    [void]$name.Append([char]$b)
                }
                if (!$ended -or $name.Length -lt 1) { throw "Missing or unterminated import name in directory $dir at descriptor $n." }
                $null = Resolve-ImportSpan $nameRva ($name.Length + 1)
                $leaf = $name.ToString()
                # Swift 6.4 Foundation imports this exact leading-underscore
                # basename. Do not broaden the basename grammar for other DLLs.
                if ($leaf -cnotmatch '^(?:[A-Za-z0-9][A-Za-z0-9_.+-]*\.[A-Za-z][A-Za-z0-9]*|(?i:_FoundationICU\.dll))$' -or
                    $leaf -match '^(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])\.') { throw "Invalid import basename in directory $dir at descriptor $n." }
                [void]$names.Add($leaf)
            }
            if (!$terminated) { throw "Unterminated or oversized import directory $dir." }
        }
        foreach ($name in ($names | Sort-Object)) { $name }
    } catch { throw ("Cannot inspect x64 imports in {0}: {1}" -f $label,$_.Exception.Message) }
    finally { $reader.Dispose() }
}

# Select explicit trusted directories before building; do not resolve DLLs from the current directory or PATH.
Assert-PlainPath $RepoRoot
# The upstream compiler wrapper is a .cmd file. Reject expansion/control characters in
# the checkout's name rather than relying on quoting across PowerShell and cmd.exe.
if ($RepoRoot -match '[%!"&|<>^]' -or $RepoRoot.Contains("`r") -or $RepoRoot.Contains("`n")) { throw 'Unsupported characters in the checkout path.' }
$script:GitExe = (Get-Command git.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
Require-PlainFile $script:GitExe
Assert-ApprovedSource
$vs = Find-VSRoot
$runtime = Get-PackagingSwiftRuntime (Join-Path $env:LOCALAPPDATA 'Programs\Swift')
$build = Ensure-PlainChild $RepoRoot '.build'
$dist = Ensure-PlainChild $build 'lumiere-dist'
$run = Ensure-PlainChild $dist ('run-' + [guid]::NewGuid().ToString('N')) -Fresh
$stage = Ensure-PlainChild $run 'stage' -Fresh
$out = Ensure-PlainChild $run 'out' -Fresh
$scratch = Ensure-PlainChild $run 'swiftpm' -Fresh
$crtRoot = Join-Path $vs 'VC\Redist\MSVC'
Assert-PlainPath $crtRoot
# Only versioned redistributables are candidates; omit toolset aliases such as v143.
$crt = @(Get-ChildItem -LiteralPath $crtRoot -Directory | Where-Object { $_.Name -match '^\d+\.\d+(?:\.\d+){1,2}$' } | ForEach-Object {
    $dir = Join-Path $_.FullName 'x64'
    if ([IO.Directory]::Exists($dir)) {
        Assert-PlainPath $dir
        Get-ChildItem -LiteralPath $dir -Directory | Where-Object { $_.Name -match '^Microsoft\.VC\d+\.CRT$' } | ForEach-Object { $_.FullName }
    }
})
if ($crt.Count -ne 1) { throw 'Expected exactly one x64 VC runtime set in the clean build image.' }
Assert-PlainPath $crt[0]

$scriptPath = Join-Path $RepoRoot 'scripts\build-windows.cmd'
$iss = Join-Path $RepoRoot 'scripts\installer.iss'
Require-PlainFile $scriptPath
Require-PlainFile $iss
Assert-ApprovedSource
$commit = $ExpectedCommit.ToLowerInvariant()
& $scriptPath build --scratch-path $scratch --build-system native -c release --product LumiereWinApp -Xlinker /SUBSYSTEM:WINDOWS -Xlinker /ENTRY:mainCRTStartup
if ($LASTEXITCODE -ne 0) { throw 'Build failed; no installer was prepared.' }
Assert-ApprovedSource
$exe = Join-Path $scratch 'x86_64-unknown-windows-msvc\release\LumiereWinApp.exe'
Require-PlainFile $exe
# Check the main executable also uses the Windows GUI subsystem.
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
    if ($Name -notmatch '^(?:[A-Za-z0-9][A-Za-z0-9_.+-]+|_FoundationICU\.dll)$') { throw 'Invalid payload file name.' }
    Require-PlainFile $Path
    Assert-PlainPath $stage
    [IO.File]::Copy($Path,(Join-Path $stage $Name),$false)
    $files.Add($Name)
}
Stage-File $exe 'Lumiere.exe'
Stage-File (Join-Path $RepoRoot 'Resources\AppIcon\AppIcon.ico') 'AppIcon.ico'
# Include both project licences and the boundary referenced by NOTICE. This is
# not a third-party runtime redistribution clearance.
Stage-File (Join-Path $RepoRoot 'LICENSE') 'LICENSE'
Stage-File (Join-Path $RepoRoot 'LICENSE-MIT') 'LICENSE-MIT'
Stage-File (Join-Path $RepoRoot 'LICENSING.md') 'LICENSING.md'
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
$stagedExe = Join-Path $stage 'Lumiere.exe'
$queue.Enqueue($stagedExe)
while ($queue.Count) {
    $binary = $queue.Dequeue()
    $imports = @(Read-Imports $binary)
    if ($binary -eq $stagedExe -and $imports.Count -eq 0) { throw 'No executable imports recognised.' }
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
        $queue.Enqueue((Join-Path $stage $dll))
    }
}
# This QA build uses Swift Foundation (including ICU for the locale/time
# functionality). Require the runtime trio even if a future scanner misses
# one: the portable directory must not depend on a development PATH.
foreach ($required in @('swiftCore.dll','Foundation.dll','_FoundationICU.dll')) {
    if ($files -notcontains $required) { throw "Required Swift runtime member not staged: $required." }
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
# Compile the expected payload hashes into the uninstaller. Do not read
# removal instructions from the installed manifest, which is mutable data.
$manifestPath = Join-Path $stage 'payload-manifest.json'
$manifestHash = (Get-FileHash -LiteralPath $manifestPath -Algorithm SHA256).Hash.ToLowerInvariant()
$inventory = @($rows) + @([ordered]@{
    name='payload-manifest.json'; bytes=(Get-Item -LiteralPath $manifestPath).Length; sha256=$manifestHash
})
$inventoryInclude = Join-Path $run 'uninstall-inventory.iss'
$codeLines = @(foreach ($entry in $inventory) {
    "  if not InstalledPayloadMatches(Target + '\$($entry.name)', '$($entry.sha256)') then Exit;"
})
[IO.File]::WriteAllLines($inventoryInclude,[string[]]$codeLines,$utf8)
function Assert-StagedPayload {
    Assert-PlainPath $stage
    $expectedNames = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($entry in $inventory) {
        $p = Join-Path $stage $entry.name
        Require-PlainFile $p
        if (-not $expectedNames.Add($entry.name) -or
            (Get-Item -LiteralPath $p).Length -ne $entry.bytes -or
            (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash -ine $entry.sha256) {
            throw 'The staged payload changed. Do not use any output from this run.'
        }
    }
    foreach ($item in Get-ChildItem -LiteralPath $stage -Force) {
        if ($item.PSIsContainer -or -not $expectedNames.Remove($item.Name)) { throw 'Unexpected staged item.' }
    }
    if ($expectedNames.Count -ne 0) { throw 'Incomplete staged payload.' }
}
Assert-ApprovedSource
Assert-StagedPayload
Write-Host "Portable QA folder (keep its files together): $stage"
Write-Host ("Manifest SHA-256: $manifestHash")
$iscc = Find-ISCC
& $iscc "/DMyAppVersion=$Version" "/DStageDir=$stage" "/DOutDir=$out" "/DPayloadInclude=$include" "/DInventoryInclude=$inventoryInclude" "/DRepoRoot=$RepoRoot" $iss
if ($LASTEXITCODE -ne 0) { throw 'Installer compilation failed; any installer output from this run is unverified.' }
Assert-ApprovedSource
Assert-StagedPayload
$baseName = "Lumiere-Setup-$Version-x64-unsigned-dev.exe"
$installer = Join-Path $out $baseName
Require-PlainFile $installer
$digest = (Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash.ToLowerInvariant()
[IO.File]::WriteAllText("$installer.sha256",("$digest  $baseName" + [Environment]::NewLine),[Text.Encoding]::ASCII)
Write-Host "Local unsigned test candidate: $installer"
Write-Host 'The checksum does not authenticate the publisher. NOT FOR DISTRIBUTION.'
