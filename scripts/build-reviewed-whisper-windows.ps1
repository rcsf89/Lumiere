# Explicit optional x64 Release build using an already reviewed static Whisper bundle.
# Default: verify only. No fetching, extraction, model loading or test execution.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{64}$')][string]$ExpectedManifestSHA256,
    [Parameter(Mandatory)][string]$Bundle,
    [Parameter(Mandatory)][string]$ReviewedManifest,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{40}$')][string]$ExpectedCommit,
    [switch]$Build
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or -not [Environment]::Is64BitProcess) { throw 'Windows x64 required.' }

$MaxManifestBytes = [long]65536
$ExpectedAbi = 'lumiere-whisper-v1'
$ExpectedArch = 'windows-x64'
$ExpectedRelease = 'v1.7.6'
$ExpectedSourceCommit = 'a8d002cfd879315632a579e73f0148d06959de36'
$ExpectedEngineLicense = 'MIT'
$ExpectedEngineName = 'whisper.lib'
$ExpectedModelFilename = 'ggml-base.bin'
$ExpectedModelRevision = 'fb5ed9369c26eaf08392504d8446da431e0fffb9'
$ExpectedModelSHA256 = '60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe'
$ExpectedModelBytes = [long]147951465
$ExpectedModelLicense = 'MIT'

$RepoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))

# Simple ASCII paths for the cmd/rc wrappers; no links, UNC or alternate data streams.
function Plain([string]$Path) {
    if ($Path -notmatch '^[A-Za-z]:\\(?:[A-Za-z0-9_.-]+\\)*[A-Za-z0-9_.-]+$') {
        throw 'Use an absolute local path with simple ASCII components and no spaces.'
    }
    if (@($Path.Substring(3).Split('\') | Where-Object { $_ -in @('.','..') -or $_.EndsWith('.') -or $_ -match '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)' }).Count) {
        throw 'Refusing reserved or ambiguous path components.'
    }
    $abs = [IO.Path]::GetFullPath($Path)
    if ($abs -cne $Path -or [IO.DriveInfo]::new([IO.Path]::GetPathRoot($abs)).DriveType -ne [IO.DriveType]::Fixed) {
        throw 'Canonical fixed local paths required.'
    }
    for ($cursor = $abs; $null -ne $cursor;) {
        $item = Get-Item -LiteralPath $cursor -Force -ErrorAction Stop
        if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Reparse points are not permitted.' }
        $parent = [IO.Directory]::GetParent($cursor)
        $cursor = if ($null -eq $parent) { $null } else { $parent.FullName }
    }
    return Get-Item -LiteralPath $abs -Force
}
function Require-PlainFile([string]$Path) {
    if ((Plain $Path).PSIsContainer) { throw 'An ordinary file is required.' }
}
function Is-Digest([object]$Value, [int]$Digits = 64) {
    return ($Value -is [string] -and $Value.Length -eq $Digits -and
            $Value -cmatch '^[0-9a-f]+$' -and $Value -notmatch '^0+$')
}
function Is-Int([object]$Value) {
    return (($Value -is [int] -or $Value -is [long]) -and
            ([decimal]$Value -eq [Math]::Truncate([decimal]$Value)))
}
function Is-Under([string]$Child, [string]$Parent) {
    return $Child.Equals($Parent, [StringComparison]::OrdinalIgnoreCase) -or
        $Child.StartsWith($Parent.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)
}
function Assert-ExactKeys([object]$Obj, [string[]]$ExpectedKeys, [string]$Context) {
    if ($null -eq $Obj -or $Obj -isnot [PSCustomObject]) { throw "Expected JSON object for $Context." }
    $actual = @($Obj.PSObject.Properties | ForEach-Object { $_.Name })
    if ($actual.Count -ne $ExpectedKeys.Count) { throw "Unexpected or missing keys in $Context." }
    $expected = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($k in $ExpectedKeys) { [void]$expected.Add($k) }
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($k in $actual) {
        if (-not $expected.Contains($k) -or -not $seen.Add($k)) {
            throw "Unexpected or duplicate key '$k' in $Context."
        }
    }
}
function Validate-Artifact([object]$Artifact, [string]$Context, [string]$RequiredName = '') {
    Assert-ExactKeys $Artifact @('name','sha256','bytes') $Context
    if ($Artifact.name -isnot [string] -or
        $Artifact.name -cnotmatch '^[A-Za-z0-9._-]{1,120}$' -or
        -not $Artifact.name.ToLowerInvariant().EndsWith('.lib') -or
        $Artifact.name.Contains('..') -or
        -not (Is-Int $Artifact.bytes) -or [long]$Artifact.bytes -le 0 -or [long]$Artifact.bytes -gt 2147483648 -or
        -not (Is-Digest $Artifact.sha256)) {
        throw "Invalid static library descriptor in $Context."
    }
    if ($RequiredName -ne '' -and $Artifact.name -cne $RequiredName) {
        throw "Expected $Context name to be '$RequiredName'."
    }
}

$root = (Plain $RepoRoot).FullName
$gitExe = (Get-Command git.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
# Git may be installed under Program Files. Verify the toolchain separately in the isolated reviewed image.
$bundleRoot = Plain $Bundle
$manifestFile = Plain $ReviewedManifest
if (-not $bundleRoot.PSIsContainer -or $manifestFile.PSIsContainer -or
    $manifestFile.Length -le 0 -or $manifestFile.Length -gt $MaxManifestBytes -or
    (Is-Under $bundleRoot.FullName $root) -or (Is-Under $root $bundleRoot.FullName) -or
    (Is-Under $manifestFile.FullName $root)) {
    throw 'Use a separate reviewed bundle and manifest (1..65536 bytes) outside the clean checkout.'
}
if (-not (Is-Digest $ExpectedManifestSHA256) -or -not (Is-Digest $ExpectedCommit 40)) { throw 'Invalid approval pins.' }

# Deny concurrent file writes and deletions through verification, compile and import inspection.
$held = [Collections.Generic.List[IO.FileStream]]::new()
function Pin-File([string]$Path, [long]$Length, [string]$Hash) {
    Require-PlainFile $Path
    if ($Length -le 0 -or -not (Is-Digest $Hash)) { throw 'Invalid expected size or digest.' }
    $stream = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    $held.Add($stream)
    if ($stream.Length -ne $Length) { throw 'A pinned input has the wrong length.' }
    $alg = [Security.Cryptography.SHA256]::Create()
    try { $actual = ([BitConverter]::ToString($alg.ComputeHash($stream))).Replace('-', '').ToLowerInvariant() }
    finally { $alg.Dispose() }
    if ($actual -cne $Hash) { throw 'A pinned input has the wrong SHA-256.' }
    $stream.Position = 0
    return $stream
}
function Hold-PlainFile([string]$Path) {
    Require-PlainFile $Path
    $stream = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    $held.Add($stream)
    return $stream
}
function Assert-Clean {
    $head = ((& $gitExe -C $root -c core.fsmonitor=false rev-parse --verify HEAD) -join '').Trim()
    if ($LASTEXITCODE -ne 0 -or $head -cne $ExpectedCommit) { throw 'Wrong Lumiere checkout revision.' }
    $status = @(& $gitExe -C $root -c core.fsmonitor=false -c core.untrackedCache=false status --porcelain=v1 --untracked-files=all --ignored=matching --ignore-submodules=none)
    if ($LASTEXITCODE -ne 0 -or @($status | Where-Object { $_ -cnotmatch '^!! \.build(?:/|$)' }).Count -ne 0) {
        throw 'Source is not a clean, approved checkout.'
    }
}
function Assert-Offline {
    if (@(Get-NetAdapter -IncludeHidden | Where-Object Status -eq Up).Count -ne 0 -or
        @(Get-NetRoute | Where-Object DestinationPrefix -in @('0.0.0.0/0','::/0')).Count -ne 0) {
        throw 'Disconnect external network access before preparing or building this profile.'
    }
    foreach ($address in Get-NetIPAddress) {
        if (-not [Net.IPAddress]::IsLoopback([Net.IPAddress]::Parse($address.IPAddress))) { throw 'Non-loopback address detected.' }
    }
}
function Find-Vcvars64 {
    $candidates = @(
        (Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat'),
        (Join-Path $env:ProgramFiles 'Microsoft Visual Studio\2022\Community\VC\Auxiliary\Build\vcvars64.bat'),
        (Join-Path $env:ProgramFiles 'Microsoft Visual Studio\2022\Enterprise\VC\Auxiliary\Build\vcvars64.bat'),
        (Join-Path $env:ProgramFiles 'Microsoft Visual Studio\2022\Professional\VC\Auxiliary\Build\vcvars64.bat'),
        (Join-Path $env:ProgramFiles 'Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat')
    )
    foreach ($candidate in $candidates) {
        if (-not [string]::IsNullOrEmpty($candidate) -and [IO.File]::Exists($candidate)) { return $candidate }
    }
    throw 'vcvars64.bat not found - install Visual Studio 2022 Build Tools (C++ workload).'
}

# Import table reader copied from package-windows.ps1: normal and delay imports, without loading the PE.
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
                $fields = @(for ($idx = 0; $idx -lt $stride; $idx += 4) { $reader.ReadUInt32() })
                if (!($fields -ne 0)) { $terminated = $true; break }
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
                for ($i = 0; $i -lt [Math]::Min([long]256, $remaining); $i++) {
                    $b = $reader.ReadByte()
                    if ($b -eq 0) { $ended = $true; break }
                    if ($b -lt 33 -or $b -gt 126) { throw "Non-ASCII/path-like import in directory $dir at descriptor $n." }
                    [void]$name.Append([char]$b)
                }
                if (!$ended -or $name.Length -lt 1) { throw "Missing or unterminated import name in directory $dir at descriptor $n." }
                $null = Resolve-ImportSpan $nameRva ($name.Length + 1)
                $leaf = $name.ToString()
                if ($leaf -cnotmatch '^[A-Za-z0-9][A-Za-z0-9_.+-]*\.[A-Za-z][A-Za-z0-9]*$' -or
                    $leaf -match '^(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])\.') { throw "Invalid import basename in directory $dir at descriptor $n." }
                [void]$names.Add($leaf)
            }
            if (!$terminated) { throw "Unterminated or oversized import directory $dir." }
        }
        foreach ($name in ($names | Sort-Object)) { $name }
    } catch { throw ("Cannot inspect x64 imports in {0}: {1}" -f $label, $_.Exception.Message) }
    finally { $reader.Dispose() }
}

try {
    Assert-Clean
    Assert-Offline
    foreach ($name in @('CFLAGS','CXXFLAGS','CPPFLAGS','LDFLAGS','SWIFTFLAGS','SWIFT_EXEC','CC','CXX',
                        'SDKROOT','TOOLCHAINS','CL','_CL_','LINK','_LINK_','INCLUDE','LIB','LIBPATH',
                        'CMAKE_TOOLCHAIN_FILE')) {
        if (-not [string]::IsNullOrEmpty([Environment]::GetEnvironmentVariable($name))) { throw "Toolchain override refused: $name" }
    }

    $stream = Pin-File $manifestFile.FullName $manifestFile.Length $ExpectedManifestSHA256
    $reader = [IO.StreamReader]::new($stream, [Text.UTF8Encoding]::new($false, $true), $false, 4096, $true)
    try { $m = $reader.ReadToEnd() | ConvertFrom-Json } finally { $reader.Dispose() }

    Assert-ExactKeys $m @(
        'schemaVersion','abi','architecture','release','sourceCommit','engineLicense',
        'staticLink','cpuOnly','engine','ggmlLibraries','model','review'
    ) 'approval manifest'

    if (-not (Is-Int $m.schemaVersion) -or [long]$m.schemaVersion -ne 1 -or
        $m.abi -isnot [string] -or $m.abi -cne $ExpectedAbi -or
        $m.architecture -isnot [string] -or $m.architecture -cne $ExpectedArch -or
        $m.release -isnot [string] -or $m.release -cne $ExpectedRelease -or
        $m.sourceCommit -isnot [string] -or $m.sourceCommit -cne $ExpectedSourceCommit -or
        $m.engineLicense -isnot [string] -or $m.engineLicense -cne $ExpectedEngineLicense -or
        $m.staticLink -isnot [bool] -or -not $m.staticLink -or
        $m.cpuOnly -isnot [bool] -or -not $m.cpuOnly) {
        throw 'Approval manifest top-level provenance or ABI pins are invalid.'
    }

    Validate-Artifact $m.engine 'engine' $ExpectedEngineName

    if ($null -eq $m.ggmlLibraries -or $m.ggmlLibraries -isnot [System.Array] -or
        $m.ggmlLibraries.Count -lt 1 -or $m.ggmlLibraries.Count -gt 16) {
        throw 'Approval manifest must list between 1 and 16 static ggmlLibraries.'
    }

    $seenLibNames = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    [void]$seenLibNames.Add($m.engine.name)
    $allArtifacts = [Collections.Generic.List[object]]::new()
    $allArtifacts.Add($m.engine)
    for ($i = 0; $i -lt $m.ggmlLibraries.Count; $i++) {
        $libEntry = $m.ggmlLibraries[$i]
        Validate-Artifact $libEntry ("ggmlLibraries[$i]")
        if (-not $seenLibNames.Add($libEntry.name)) {
            throw "Duplicate static library name in approval manifest: $($libEntry.name)"
        }
        $allArtifacts.Add($libEntry)
    }

    Assert-ExactKeys $m.model @('filename','revision','sha256','bytes','multilingual','license') 'model'
    if ($m.model.filename -isnot [string] -or $m.model.filename -cne $ExpectedModelFilename -or
        $m.model.revision -isnot [string] -or $m.model.revision -cne $ExpectedModelRevision -or
        $m.model.sha256 -isnot [string] -or $m.model.sha256 -cne $ExpectedModelSHA256 -or
        -not (Is-Int $m.model.bytes) -or [long]$m.model.bytes -ne $ExpectedModelBytes -or
        $m.model.multilingual -isnot [bool] -or -not $m.model.multilingual -or
        $m.model.license -isnot [string] -or $m.model.license -cne $ExpectedModelLicense) {
        throw 'Approval manifest model pins do not match the approved multilingual ggml-base.bin candidate.'
    }

    Assert-ExactKeys $m.review @(
        'approved','staticReviewReportSHA256','dependencyInventorySHA256','isolatedValidationReportSHA256'
    ) 'review'
    if ($m.review.approved -isnot [bool] -or -not $m.review.approved -or
        -not (Is-Digest $m.review.staticReviewReportSHA256) -or
        -not (Is-Digest $m.review.dependencyInventorySHA256) -or
        -not (Is-Digest $m.review.isolatedValidationReportSHA256)) {
        throw 'Approval manifest review section is not approved or is missing valid SHA-256 evidence digests.'
    }

    # Verify required directories and pin all reviewed static libraries, headers and model weights.
    foreach ($sub in @('include','lib','model','notices')) {
        $subItem = Plain (Join-Path $bundleRoot.FullName $sub)
        if (-not $subItem.PSIsContainer) { throw "Required bundle directory missing: $sub" }
    }
    $whisperHeader = Join-Path $bundleRoot.FullName 'include\whisper.h'
    Require-PlainFile $whisperHeader

    $pinnedLibRel = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $libs = [Collections.Generic.List[string]]::new()
    foreach ($artifact in $allArtifacts) {
        $rel = 'lib/' + $artifact.name
        [void]$pinnedLibRel.Add($rel)
        $libPath = Join-Path $bundleRoot.FullName ('lib\' + $artifact.name)
        $libStream = Pin-File $libPath ([long]$artifact.bytes) $artifact.sha256
        # Signature alone cannot prove this archive has no import objects.
        # Static closure review and PE import checking remain mandatory.
        $magic = New-Object byte[] 8
        if ($libStream.Read($magic, 0, 8) -ne 8 -or [Text.Encoding]::ASCII.GetString($magic) -cne ("!<arch>" + [char]10)) {
            throw "Expected a COFF archive: $rel"
        }
        $libStream.Position = 0
        $libs.Add($libPath)
    }

    $modelPath = Join-Path $bundleRoot.FullName ('model\' + $ExpectedModelFilename)
    $null = Pin-File $modelPath $ExpectedModelBytes $ExpectedModelSHA256

    # Walk explicitly; never descend through a junction or any unreviewed subtree.
    $allowedTopDirs = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($d in @('include','lib','model','notices')) { [void]$allowedTopDirs.Add($d) }

    function Verify-Tree([string]$Directory, [bool]$LockUnpinned) {
        $null = Plain $Directory
        $noticesFound = 0
        foreach ($child in Get-ChildItem -LiteralPath $Directory -Force) {
            $null = Plain $child.FullName
            $relative = $child.FullName.Substring($bundleRoot.FullName.Length + 1).Replace('\', '/')
            if ($child.PSIsContainer) {
                $topDir = $relative.Split('/')[0]
                if (-not $allowedTopDirs.Contains($topDir) -or
                    $relative -imatch '^(?:lib|model)/') {
                    throw "Unexpected directory in reviewed Whisper bundle: $relative"
                }
                $noticesFound += Verify-Tree $child.FullName $LockUnpinned
                continue
            }
            if ($relative -imatch '^lib/') {
                if (-not $pinnedLibRel.Contains($relative)) {
                    throw "Unpinned file under lib/ in reviewed Whisper bundle: $relative"
                }
            } elseif ($relative -imatch '^model/') {
                if (-not $relative.Equals('model/' + $ExpectedModelFilename, [StringComparison]::OrdinalIgnoreCase)) {
                    throw "Unexpected file under model/ in reviewed Whisper bundle: $relative"
                }
            } elseif ($relative -imatch '^include/') {
                if ($relative -cnotmatch '^(?i)include/(?:[A-Za-z0-9_-][A-Za-z0-9_.-]*/)*[A-Za-z0-9_-][A-Za-z0-9_.-]*\.(?:h|hpp|inc)$') {
                    throw "Unexpected file under include/ in reviewed Whisper bundle: $relative"
                }
                if ($LockUnpinned) { $null = Hold-PlainFile $child.FullName }
            } elseif ($relative -imatch '^notices/') {
                if ($relative -cnotmatch '^(?i)notices/(?:[A-Za-z0-9_-][A-Za-z0-9_.-]*/)*[A-Za-z0-9_-][A-Za-z0-9_.-]*\.(?:txt|md)$') {
                    throw "Unexpected file under notices/ in reviewed Whisper bundle: $relative"
                }
                if ($LockUnpinned) { $null = Hold-PlainFile $child.FullName }
                $noticesFound++
            } else {
                throw "Unexpected file in reviewed Whisper bundle: $relative"
            }
        }
        return $noticesFound
    }

    $noticeCount = Verify-Tree $bundleRoot.FullName $true
    if ($noticeCount -lt 1) { throw 'At least one .txt or .md licence/notice file is required under notices/.' }

    if (!$Build) {
        Write-Output 'Reviewed Whisper bundle and approval manifest verified. No compiler, model or application was started. Use -Build only on the approved isolated image.'
        return
    }

    $buildRoot = Join-Path $root '.build'
    if (-not [IO.Directory]::Exists($buildRoot)) { $null = New-Item -ItemType Directory -Path $buildRoot }
    $null = Plain $buildRoot
    $scratch = Join-Path $buildRoot ('reviewed-whisper-' + [guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $scratch
    $null = Plain $scratch

    $rcPath = Join-Path $scratch 'lumiere-whisper-resources.rc'
    $resPath = Join-Path $scratch 'lumiere-whisper-resources.res'
    $rcContent = @(
        'LANGUAGE 0, 0'
        ('LUMIERE_WHISPER_APPROVAL_V1 RCDATA "{0}"' -f $manifestFile.FullName.Replace('\', '\\'))
        ('LUMIERE_WHISPER_MODEL_V1 RCDATA "{0}"' -f $modelPath.Replace('\', '\\'))
    ) -join "`r`n"
    [IO.File]::WriteAllText($rcPath, $rcContent + "`r`n", [Text.Encoding]::ASCII)
    Require-PlainFile $rcPath

    $vcvars = Find-Vcvars64
    Assert-Clean
    Assert-Offline
    & $env:ComSpec /d /s /c "call `"$vcvars`" >nul && rc.exe /nologo /fo `"$resPath`" `"$rcPath`""
    if ($LASTEXITCODE -ne 0) { throw 'Resource compiler (rc.exe) failed; no approved build exists.' }
    Require-PlainFile $resPath

    $argsNative = @(
        '-Xcxx', '-DLUMIERE_WITH_REVIEWED_WHISPER=1',
        '-Xcxx', ('-DLUMIERE_WHISPER_MODEL_BYTES={0}ULL' -f $ExpectedModelBytes),
        '-Xcxx', ('-DLUMIERE_WHISPER_MODEL_SHA256=\"{0}\"' -f $ExpectedModelSHA256),
        '-Xcxx', ('-DLUMIERE_WHISPER_MANIFEST_SHA256=\"{0}\"' -f $ExpectedManifestSHA256),
        '-Xcxx', ('-I' + (Join-Path $bundleRoot.FullName 'include'))
    )
    foreach ($path in $libs) { $argsNative += @('-Xlinker', $path) }
    $argsNative += @('-Xlinker', 'bcrypt.lib', '-Xlinker', $resPath)
    if (($argsNative -join ' ').Length -gt 6000) {
        throw 'Use a shorter bundle path; do not truncate the approved linker inputs.'
    }

    $cmd = Join-Path $root 'scripts\build-windows.cmd'
    Require-PlainFile $cmd
    Assert-Clean
    Assert-Offline
    & $cmd build --build-system native --scratch-path $scratch -c release --product LumiereWinApp -Xlinker /SUBSYSTEM:WINDOWS -Xlinker /ENTRY:mainCRTStartup @argsNative
    if ($LASTEXITCODE -ne 0) { throw 'Compiler/linker failed; no approved build exists.' }

    Assert-Clean
    Assert-Offline
    $null = Verify-Tree $bundleRoot.FullName $false

    $exe = [IO.Path]::GetFullPath((Join-Path $scratch 'x86_64-unknown-windows-msvc/release/LumiereWinApp.exe'))
    $imports = @(Read-Imports $exe)
    $forbiddenImports = '(?i)(?:whisper|ggml|cuda|cublas|cudnn|vulkan|opencl|directml|ffmpeg|avcodec|avformat|avutil)'
    foreach ($name in $imports) {
        if ($name -match $forbiddenImports) {
            throw "Forbidden PE import detected: $name; build is not approved."
        }
    }
    if (-not ($imports | Where-Object { $_.Equals('bcrypt.dll', [StringComparison]::OrdinalIgnoreCase) })) {
        throw 'Required CNG import bcrypt.dll is missing from LumiereWinApp.exe.'
    }

    Get-FileHash -LiteralPath $exe -Algorithm SHA256
    Write-Output 'Reviewed Whisper build passed static PE import checks only. No model or application has been executed. Further packaging and runtime validation are required.'
} finally {
    foreach ($file in $held) { $file.Dispose() }
}
