# Explicit optional x64 Release build using an already reviewed static speech bundle.
# Default: verify only. No fetching, extraction, model loading or test execution.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Bundle,
    [Parameter(Mandatory)][string]$ReviewedManifest,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{64}$')][string]$ExpectedManifestSHA256,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{40}$')][string]$ExpectedCommit,
    [switch]$Build
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or -not [Environment]::Is64BitProcess) { throw 'Windows x64 required.' }
$RepoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
# Simple ASCII paths for the cmd wrapper; no links, UNC or alternate data streams.
function Plain([string]$Path) {
    if ($Path -notmatch '^[A-Za-z]:\\(?:[A-Za-z0-9_.-]+\\)*[A-Za-z0-9_.-]+$') {
        throw 'Use an absolute local path with simple ASCII components and no spaces.'
    }
    if (@($Path.Substring(3).Split('\') | Where-Object { $_ -in @('.','..') -or $_.EndsWith('.') -or $_ -match '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)' }).Count) { throw 'Refusing reserved or ambiguous path components.' }
    $abs = [IO.Path]::GetFullPath($Path)
    if ($abs -cne $Path -or [IO.DriveInfo]::new([IO.Path]::GetPathRoot($abs)).DriveType -ne [IO.DriveType]::Fixed) {
        throw 'Canonical fixed local paths required.'
    }
    for ($cursor=$abs; $null -ne $cursor;) {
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
function Is-Digest([object]$Value, [int]$Digits=64) {
    return ($Value -is [string] -and $Value.Length -eq $Digits -and
            $Value -cmatch '^[0-9a-f]+$' -and $Value -notmatch '^0+$')
}
function Evidence([object]$Value) {
    return ($Value -is [string] -and $Value.Trim().Length -ge 12 -and $Value -notmatch '^(pendente|unconfirmed|unknown|placeholder)')
}
function Is-Under([string]$Child, [string]$Parent) {
    return $Child.Equals($Parent,[StringComparison]::OrdinalIgnoreCase) -or
        $Child.StartsWith($Parent.TrimEnd('\') + '\',[StringComparison]::OrdinalIgnoreCase)
}
$root = (Plain $RepoRoot).FullName
$gitExe=(Get-Command git.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
# Git may be installed under Program Files. Verify the toolchain separately in the isolated reviewed image.
$bundleRoot = Plain $Bundle
$manifestFile = Plain $ReviewedManifest
if (-not $bundleRoot.PSIsContainer -or $manifestFile.PSIsContainer -or $manifestFile.Length -gt 1MB -or
    (Is-Under $bundleRoot.FullName $root) -or (Is-Under $root $bundleRoot.FullName) -or
    (Is-Under $manifestFile.FullName $root)) { throw 'Use a separate reviewed bundle and manifest outside the clean checkout.' }
if (-not (Is-Digest $ExpectedManifestSHA256) -or -not (Is-Digest $ExpectedCommit 40)) { throw 'Invalid approval pins.' }
# Deny concurrent file writes and deletions through verification, compile and import inspection.
$held = [Collections.Generic.List[IO.FileStream]]::new()
function Pin-File([string]$Path, [long]$Length, [string]$Hash) {
    Require-PlainFile $Path
    if ($Length -le 0 -or -not (Is-Digest $Hash)) { throw 'Invalid expected size or digest.' }
    $stream = [IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
    $held.Add($stream)
    if ($stream.Length -ne $Length) { throw 'A pinned input has the wrong length.' }
    $alg = [Security.Cryptography.SHA256]::Create()
    try { $actual = ([BitConverter]::ToString($alg.ComputeHash($stream))).Replace('-','').ToLowerInvariant() }
    finally { $alg.Dispose() }
    if ($actual -cne $Hash) { throw 'A pinned input has the wrong SHA-256.' }
    $stream.Position = 0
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
                # Static speech libraries do not make Swift Foundation static.
                # This exact Swift runtime filename may appear in the still-
                # reviewed application PE import list; no other exception.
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

try {
    Assert-Clean
    Assert-Offline
    foreach ($name in @('CFLAGS','CXXFLAGS','CPPFLAGS','LDFLAGS','SWIFTFLAGS','SWIFT_EXEC','CC','CXX',
                      'SDKROOT','TOOLCHAINS','CL','_CL_','LINK','_LINK_','INCLUDE','LIB','LIBPATH',
                      'CMAKE_TOOLCHAIN_FILE')) {
        if (-not [string]::IsNullOrEmpty([Environment]::GetEnvironmentVariable($name))) { throw "Toolchain override refused: $name" }
    }
    $stream = Pin-File $manifestFile.FullName $manifestFile.Length $ExpectedManifestSHA256
    $reader = [IO.StreamReader]::new($stream,[Text.UTF8Encoding]::new($false,$true),$false,4096,$true)
    try { $m = $reader.ReadToEnd() | ConvertFrom-Json } finally { $reader.Dispose() }
    if ($m.schemaVersion -ne 1 -or $m.reviewed -isnot [bool] -or -not $m.reviewed -or
        $m.projectCommit -cne $ExpectedCommit -or $m.sherpaCommit -cne '932f9164ec942b0dc7599cc2aa11499b76cf74bd' -or
        $m.onnxRuntimeVersion -cne '1.23.2' -or $m.profile -cne 'windows-x64-release-md-cpu-static' -or
        $m.noDynamicPlugins -isnot [bool] -or -not $m.noDynamicPlugins -or -not (Evidence $m.reviewEvidence) -or
        -not (Evidence $m.dependencyClosureEvidence) -or -not (Evidence $m.toolchainEvidence)) {
        throw 'Missing explicitly reviewed provenance, static dependency closure or toolchain evidence.'
    }
    $expectedImports=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($name in @($m.allowedDirectImports)) {
        # Admission of the spelling is not approval: this must still be in
        # the independently hashed, explicitly reviewed direct-import list.
        if ($name -isnot [string] -or $name -notmatch '^(?:[a-z0-9][a-z0-9_.+-]{0,126}\.dll|_FoundationICU\.dll)$' -or
            $name -match 'sherpa|onnx|cuda|cudnn|nvinfer|directml|openvino' -or -not $expectedImports.Add($name)) {
            throw 'Invalid reviewed direct import name; do not approve external speech engine DLLs.'
        }
    }
    if (!$expectedImports.Contains('kernel32.dll') -or !$expectedImports.Contains('swiftCore.dll')) { throw 'Expected reviewed application import list is incomplete.' }
    $inventory=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $libs=[Collections.Generic.List[string]]::new()
    foreach ($entry in @($m.files)) {
        if ($entry.path -isnot [string] -or $entry.path -cnotmatch '^(include|lib|notices)/(?:[A-Za-z0-9_-][A-Za-z0-9_.-]*/)*[A-Za-z0-9_-][A-Za-z0-9_.-]*$' -or
            -not $inventory.Add($entry.path) -or
            ($entry.bytes -isnot [int] -and $entry.bytes -isnot [long]) -or [decimal]$entry.bytes -ne [Math]::Truncate([decimal]$entry.bytes) -or
            $entry.bytes -lt 1 -or $entry.bytes -gt 2147483648 -or -not (Is-Digest $entry.sha256)) {
            throw 'Unexpected, duplicated or unpinned file in the bundle inventory.'
        }
        if ($entry.path -notmatch '^lib/[^/]+\.lib$|^include/.+\.(h|hpp|inc)$|^notices/.+\.(txt|md)$') {
            throw 'Only pinned headers, static COFF archives and licence texts are accepted.'
        }
        $path = Join-Path $bundleRoot.FullName ($entry.path.Replace('/','\'))
        $file = Pin-File $path ([long]$entry.bytes) $entry.sha256
        if ($entry.path.StartsWith('lib/')) {
            # Signature alone cannot prove this archive has no import objects.
            # Static closure review and PE import checking remain mandatory.
            $magic = New-Object byte[] 8
            if ($file.Read($magic,0,8) -ne 8 -or [Text.Encoding]::ASCII.GetString($magic) -cne ("!<arch>"+[char]10)) {
                throw 'Expected a COFF archive.'
            }
            $file.Position=0
            $libs.Add($path)
        }
    }
    if (!$inventory.Contains('include/sherpa-onnx/c-api/c-api.h') -or
        !$inventory.Contains('lib/sherpa-onnx-c-api.lib') -or $libs.Count -lt 2 -or
        @($inventory | Where-Object { $_ -match '^lib/onnxruntime[^/]*\.lib$' }).Count -eq 0 -or
        @($inventory | Where-Object { $_ -like 'notices/*' }).Count -eq 0) { throw 'Incomplete static engine bundle.' }
    # Walk explicitly; never descend through a junction or any unreviewed subtree.
    function Verify-Tree([string]$Directory) {
        $null = Plain $Directory
        foreach ($child in Get-ChildItem -LiteralPath $Directory -Force) {
            $null = Plain $child.FullName
            if ($child.PSIsContainer) { Verify-Tree $child.FullName; continue }
            $relative=$child.FullName.Substring($bundleRoot.FullName.Length+1).Replace('\','/')
            if (!$inventory.Contains($relative)) { throw 'Unreviewed extra file in the engine bundle.' }
        }
    }
    Verify-Tree $bundleRoot.FullName
    $argsNative=@('-Xcxx','-DLUMIERE_WITH_REVIEWED_TRANSDUCER=1','-Xcxx',('-I'+(Join-Path $bundleRoot.FullName 'include')))
    foreach ($path in $libs) { $argsNative+=@('-Xlinker',$path) }
    $argsNative+=@('-Xlinker','bcrypt.lib')
    if (($argsNative -join ' ').Length -gt 6000) { throw 'Use a shorter bundle path; do not truncate the approved linker inputs.' }

    if (!$Build) {
        Write-Output 'Static speech bundle checked. No compiler, model or application was started. Use -Build only on the approved isolated image.'
        return
    }
    $buildRoot = Join-Path $root '.build'
    if (-not [IO.Directory]::Exists($buildRoot)) { $null=New-Item -ItemType Directory -Path $buildRoot }
    $null=Plain $buildRoot
    $scratch = Join-Path $buildRoot ('reviewed-transducer-'+[guid]::NewGuid().ToString('N'))
    $null=New-Item -ItemType Directory -Path $scratch
    $null=Plain $scratch
    $cmd=Join-Path $root 'scripts\build-windows.cmd'
    Require-PlainFile $cmd
    Assert-Clean
    Assert-Offline
    & $cmd build --build-system native --scratch-path $scratch -c release --product LumiereWinApp -Xlinker /SUBSYSTEM:WINDOWS -Xlinker /ENTRY:mainCRTStartup @argsNative
    if ($LASTEXITCODE -ne 0) { throw 'Compiler/linker failed; no approved build exists.' }
    Assert-Clean
    Assert-Offline
    Verify-Tree $bundleRoot.FullName
    $exe = [IO.Path]::GetFullPath((Join-Path $scratch 'x86_64-unknown-windows-msvc/release/LumiereWinApp.exe'))
    foreach ($name in (Read-Imports $exe)) {
        if (!$expectedImports.Contains($name)) { throw "Unexpected direct PE import: $name; build is not approved." }
    }
    Get-FileHash -LiteralPath $exe -Algorithm SHA256
    Write-Output 'Static speech build passed the direct import check only. No model or application has been executed. Further packaging and runtime validation are required.'
} finally {
    foreach ($file in $held) { $file.Dispose() }
}
