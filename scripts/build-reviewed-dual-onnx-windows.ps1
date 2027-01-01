# Explicit reviewed dual ASR Release build. Verify-only by default: no compiler,
# model inference, application, download, installation or approval generation.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Bundle,
    [Parameter(Mandatory)][string]$Models,
    [Parameter(Mandatory)][string]$ReviewedManifest,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{64}$')][string]$ExpectedManifestSHA256,
    [switch]$Build
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
if ($PSVersionTable.PSVersion.Major -lt 7 -or ![Environment]::Is64BitProcess -or
    [Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) { throw 'PowerShell 7+ on Windows x64 required.' }
$RepoRoot=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
# Simple ASCII paths for the cmd wrapper; no links, UNC or alternate data streams.
function Plain([string]$Path) {
    if ($Path -notmatch '^[A-Za-z]:\\(?:[A-Za-z0-9_.+@-]+\\)*[A-Za-z0-9_.+@-]+$') {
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


function Read-PinnedJson([IO.FileStream]$Stream) {
    $Stream.Position=0
    $reader=[IO.StreamReader]::new($Stream,[Text.UTF8Encoding]::new($false,$true),$false,4096,$true)
    try { $raw=$reader.ReadToEnd() } finally { $reader.Dispose(); $Stream.Position=0 }
    $doc=[System.Text.Json.JsonDocument]::Parse($raw)
    function Check-Json([System.Text.Json.JsonElement]$Element) {
        if ($Element.ValueKind -eq [System.Text.Json.JsonValueKind]::Object) {
            $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($prop in $Element.EnumerateObject()) {
                if (!$seen.Add($prop.Name)) { throw 'Duplicate or case-conflicting JSON key.' }
                Check-Json $prop.Value
            }
        } elseif ($Element.ValueKind -eq [System.Text.Json.JsonValueKind]::Array) {
            foreach ($item in $Element.EnumerateArray()) { Check-Json $item }
        }
    }
    try { Check-Json $doc.RootElement } finally { $doc.Dispose() }
    return ConvertFrom-Json -InputObject $raw -AsHashtable -Depth 60
}
function Safe-Relative([string]$Value) {
    if ($Value -cnotmatch '^[A-Za-z0-9_.+@-]+(?:/[A-Za-z0-9_.+@-]+)*$' -or
        @($Value.Split('/') | Where-Object { $_ -in @('.','..') -or $_.EndsWith('.') -or $_ -match '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)' }).Count) {
        throw 'Invalid relative inventory path.'
    }
    $Value
}
function Join-Checked([string]$Root,[string]$Relative) {
    $path=Join-Path $Root ((Safe-Relative $Relative).Replace('/','\'))
    if (!(Is-Under ([IO.Path]::GetFullPath($path)) $Root)) { throw 'Inventory path escaped its root.' }
    $path
}
function Pin-Entry([string]$Root,[object]$Entry,[long]$Maximum=2147483648) {
    if ($Entry.path -isnot [string] -or !(Is-Digest $Entry.sha256) -or
        ($Entry.bytes -isnot [int] -and $Entry.bytes -isnot [long]) -or $Entry.bytes -le 0 -or $Entry.bytes -gt $Maximum) {
        throw 'Invalid path, size or digest in an inventory.'
    }
    Pin-File (Join-Checked $Root $Entry.path) ([long]$Entry.bytes) $Entry.sha256
}
function Walk-Files([string]$Root,[string]$Directory) {
    $null=Plain $Directory
    foreach ($child in Get-ChildItem -LiteralPath $Directory -Force) {
        $null=Plain $child.FullName
        if ($child.PSIsContainer) { Walk-Files $Root $child.FullName; continue }
        if ($child.LinkType) { throw 'File links are refused.' }
        $relative=$child.FullName.Substring($Root.Length+1).Replace('\','/')
        Safe-Relative $relative
    }
}
function Require-ExactSet([string[]]$Expected,[string[]]$Actual,[string]$Description) {
    $a=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $b=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($entry in $Expected) { if (!$a.Add($entry)) { throw "Duplicate $Description." } }
    foreach ($entry in $Actual) { if (!$b.Add($entry)) { throw "Duplicate $Description." } }
    if (!$a.SetEquals($b)) { throw "Inventory mismatch: $Description." }
}
function Source-Files([string]$Root) {
    foreach ($leaf in @('Package.swift','README.md','LICENSE','LICENSE-MIT','LICENSING.md','NOTICE','SECURITY.md','PRIVACY.md','ASSET-PROVENANCE.md','CONTRIBUTING.md','AGENT-RISK.md','.gitattributes','.gitignore')) { $leaf }
    if (Test-Path -LiteralPath (Join-Path $Root 'Package.resolved') -PathType Leaf) { 'Package.resolved' }
    foreach ($dir in @('Sources','Tests','Resources','scripts','docs')) {
        Walk-Files $Root (Join-Path $Root $dir)
    }
}
function Copy-Pinned([IO.FileStream]$Stream,[string]$Destination) {
    $null=[IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Destination))
    $null=Plain ([IO.Path]::GetDirectoryName($Destination))
    $copy=[IO.File]::Open($Destination,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try { $Stream.Position=0; $Stream.CopyTo($copy); $copy.Flush($true) }
    finally { $copy.Dispose(); $Stream.Position=0 }
}

try {
    $root=(Plain $RepoRoot).FullName
    $bundleRoot=Plain $Bundle; $modelRoot=Plain $Models; $manifestFile=Plain $ReviewedManifest
    if (!$bundleRoot.PSIsContainer -or !$modelRoot.PSIsContainer -or $manifestFile.PSIsContainer -or
        $manifestFile.Length -le 0 -or $manifestFile.Length -gt 65536 -or !(Is-Digest $ExpectedManifestSHA256) -or
        (Is-Under $bundleRoot.FullName $root) -or (Is-Under $root $bundleRoot.FullName) -or
        (Is-Under $modelRoot.FullName $root) -or (Is-Under $root $modelRoot.FullName) -or
        (Is-Under $manifestFile.FullName $root) -or (Is-Under $bundleRoot.FullName $modelRoot.FullName) -or (Is-Under $modelRoot.FullName $bundleRoot.FullName)) {
        throw 'Separate fixed local roots for source, static bundle, models and external approval manifest required.'
    }
    $manifestStream=Pin-File $manifestFile.FullName $manifestFile.Length $ExpectedManifestSHA256
    $m=Read-PinnedJson $manifestStream
    if ($m.schemaVersion -ne 2 -or $m.profile -cne 'windows-x64-release-md-cpu-static-dual-onnx' -or
        $m.reviewed -isnot [bool] -or !$m.reviewed -or $m.review.staticClosureVerified -isnot [bool] -or !$m.review.staticClosureVerified -or
        $m.review.exactStaticRuntimeValidated -isnot [bool] -or !$m.review.exactStaticRuntimeValidated -or
        $m.review.qualityAccepted -isnot [bool] -or !$m.review.qualityAccepted -or
        $m.runtime.sherpaCommit -cne '8af2b17192c6b4b39eb69d047904b4888415f0bc' -or
        $m.runtime.sourceTree -cne '04427909a404dc32ec1f75458570ad5ebf580786' -or
        $m.runtime.reportedGitSHA -cne 'a6201488' -or
        $m.runtime.sherpaVersion -cne '2.0.4' -or
        $m.runtime.onnxRuntimeVersion -cne '1.32.0' -or
        $m.modelRoot -cne $modelRoot.FullName -or $m.runtime.staticCPU -isnot [bool] -or !$m.runtime.staticCPU -or
        $m.runtime.noDynamicPlugins -isnot [bool] -or !$m.runtime.noDynamicPlugins) {
        throw 'Reviewed dual ASR schema, static exact-runtime validation and explicit quality approval required. Shared/nightly QA outcomes do not satisfy this gate.'
    }
    # Bind actual review reports and source snapshot to the independently approved manifest bytes.
    $evidenceRoot=$manifestFile.DirectoryName
    Require-ExactSet @('static-runtime-review','exact-static-runtime-validation','toolchain-review') @($m.review.evidence | ForEach-Object { $_.role }) 'review evidence roles'
    foreach ($entry in @($m.review.evidence)) {
        if ($entry.path -cnotmatch '^[A-Za-z0-9_.+@-]+\.(md|txt|json)$') { throw 'Expected independent evidence file.' }
        $null=Pin-Entry $evidenceRoot $entry 16777216
    }
    if ($m.sourceInventory.path -cne 'dual-onnx-source-inventory.json') { throw 'Unexpected source-inventory name.' }
    $sourceInventoryStream=Pin-Entry $evidenceRoot $m.sourceInventory 16777216
    $sourceInventory=Read-PinnedJson $sourceInventoryStream
    if ($sourceInventory.schemaVersion -ne 1) { throw 'Invalid source inventory version.' }
    Require-ExactSet @(Source-Files $root) @($sourceInventory.files | ForEach-Object { $_.path }) 'source input files'
    $sourceFiles=[Collections.Generic.Dictionary[string,IO.FileStream]]::new([StringComparer]::Ordinal)
    foreach ($entry in @($sourceInventory.files)) {
        $sourceFiles.Add($entry.path,(Pin-Entry $root $entry 268435456))
    }
    $template=Read-PinnedJson $sourceFiles['docs/lumiere/dual-onnx-approval-manifest.template.json']

    # A model pin cannot be extended by adding unknown graph families or external tensor files.
    Require-ExactSet @($template.models | ForEach-Object { $_.id }) @($m.models | ForEach-Object { $_.id }) 'fixed model ids'
    foreach ($candidate in @($template.models)) {
        $approved=@($m.models | Where-Object id -CEQ $candidate.id)[0]
        if ($approved.directory -cne $candidate.directory -or $approved.license -cne $candidate.license -or
            $approved.upstream -cne $candidate.upstream -or $approved.releaseAssetId -ne $candidate.releaseAssetId -or
            $approved.archive.path -cne $candidate.archive.path -or $approved.archive.sha256 -cne $candidate.archive.sha256 -or
            $approved.archive.bytes -ne $candidate.archive.bytes) { throw 'Fixed model provenance mismatch.' }
        $null=Pin-Entry $modelRoot.FullName $approved.archive
        Require-ExactSet @($candidate.files | ForEach-Object { $_.path }) @($approved.files | ForEach-Object { $_.path }) 'model graph/sidecar paths'
        foreach ($pin in @($candidate.files)) {
            $entry=@($approved.files | Where-Object path -CEQ $pin.path)[0]
            if ($entry.sha256 -cne $pin.sha256 -or $entry.bytes -ne $pin.bytes) { throw 'Model graph, external weights, tokens or configuration mismatch.' }
            $null=Pin-Entry $modelRoot.FullName $entry
        }
    }
    Require-ExactSet @($template.modelEvidence | ForEach-Object { $_.path }) @($m.modelEvidence | ForEach-Object { $_.path }) 'model provenance/license paths'
    foreach ($pin in @($template.modelEvidence)) {
        $entry=@($m.modelEvidence | Where-Object path -CEQ $pin.path)[0]
        if ($entry.sha256 -cne $pin.sha256 -or $entry.bytes -ne $pin.bytes) { throw 'Model provenance/license mismatch.' }
        $null=Pin-Entry $modelRoot.FullName $entry 16777216
    }
    # Reject unexpected files in model package tree, including surprising sidecars.
    $modelPaths=@($m.models | ForEach-Object { $_.archive.path; $_.files | ForEach-Object { $_.path } })+@($m.modelEvidence | ForEach-Object { $_.path })
    Require-ExactSet $modelPaths @(Walk-Files $modelRoot.FullName $modelRoot.FullName) 'complete model package'
    $libs=[Collections.Generic.List[string]]::new()
    $notices=[ordered]@{}
    $runtimePaths=@($m.runtime.files | ForEach-Object { $_.path })
    Require-ExactSet $runtimePaths @(Walk-Files $bundleRoot.FullName $bundleRoot.FullName) 'complete static runtime bundle'
    foreach ($entry in @($m.runtime.files)) {
        if ($entry.path -cnotmatch '^lib/[^/]+\.lib$|^include/.+\.(h|hpp|inc)$|^notices/.+\.(txt|md)$') {
            throw 'Only reviewed headers, static COFF archives, and notices are admitted.'
        }
        $file=Pin-Entry $bundleRoot.FullName $entry
        if ($entry.path.StartsWith('lib/')) {
            $magic=[byte[]]::new(8)
            if ($file.Read($magic,0,8) -ne 8 -or [Text.Encoding]::ASCII.GetString($magic) -cne ("!<arch>"+[char]10)) {
                throw 'Expected ordinary static COFF archive; no PE/DLL allowed.'
            }
            $file.Position=0
            $libs.Add((Join-Checked $bundleRoot.FullName $entry.path))
        } elseif ($entry.path.StartsWith('notices/')) { $notices[$entry.path]=$file }
    }
    if ('include/sherpa-onnx/c-api/c-api.h' -cnotin $runtimePaths -or
        'lib/sherpa-onnx-c-api.lib' -cnotin $runtimePaths -or $libs.Count -lt 2 -or
        @($runtimePaths | Where-Object { $_ -match '^lib/onnxruntime[^/]*\.lib$' }).Count -lt 1 -or $notices.Count -eq 0) {
        throw 'Incomplete static Sherpa/ONNX Runtime closure.'
    }
    $systemLibs=@($m.runtime.systemLibraries)
    $allowedSystem=@('bcrypt.lib','advapi32.lib','ole32.lib','oleaut32.lib','shell32.lib','shlwapi.lib','user32.lib','kernel32.lib','version.lib','psapi.lib','ws2_32.lib','rpcrt4.lib','userenv.lib','uuid.lib','crypt32.lib','synchronization.lib','dbghelp.lib','winmm.lib','setupapi.lib')
    foreach ($lib in $systemLibs) { if ($lib -cnotin $allowedSystem) { throw 'Unapproved system library.' } }
    if ('bcrypt.lib' -cnotin $systemLibs) { throw 'Required bcrypt.lib missing.' }
    Require-ExactSet @('LumiereWinApp.exe','lumiere-win.exe') @($m.allowedDirectImports.Keys) 'reviewed import targets'
    foreach ($binary in $m.allowedDirectImports.Keys) {
        $names=@($m.allowedDirectImports[$binary])
        $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($name in $names) {
            if ($name -isnot [string] -or $name -notmatch '^(?:[a-z0-9][a-z0-9_.+-]{0,126}\.dll|_FoundationICU\.dll)$' -or
                $name -match 'sherpa|onnx|cuda|cudnn|nvinfer|directml|openvino' -or !$seen.Add($name)) {
                throw 'Unapproved direct or delay import.'
            }
        }
        if (!$seen.Contains('kernel32.dll') -or !$seen.Contains('swiftCore.dll')) { throw 'Reviewed direct-import list incomplete.' }
    }
    if (!$Build) { Write-Output 'Exact reviewed source, static engine, models and evidence verified. No build, inference or application started.'; return }

    # Never disable a network adapter. Build only on an already isolated Windows image.
    Assert-Offline
    foreach ($name in @('CFLAGS','CXXFLAGS','CPPFLAGS','LDFLAGS','SWIFTFLAGS','SWIFT_EXEC','CC','CXX','SDKROOT','TOOLCHAINS','CL','_CL_','LINK','_LINK_','INCLUDE','LIB','LIBPATH','CMAKE_TOOLCHAIN_FILE')) {
        if (![string]::IsNullOrEmpty([Environment]::GetEnvironmentVariable($name))) { throw "Unreviewed toolchain override: $name" }
    }
    $buildRoot=Join-Path $root '.build'
    if (![IO.Directory]::Exists($buildRoot)) { $null=[IO.Directory]::CreateDirectory($buildRoot) }
    $null=Plain $buildRoot
    $scratch=Join-Path $buildRoot ('reviewed-dual-onnx-'+[guid]::NewGuid().ToString('N'))
    $null=[IO.Directory]::CreateDirectory($scratch); $null=Plain $scratch
    $snapshot=Join-Path $scratch 'source'; $stage=Join-Path $scratch 'pins'; $target=Join-Path $scratch 'build'
    foreach ($dir in @($snapshot,$stage,$target)) { $null=[IO.Directory]::CreateDirectory($dir); $null=Plain $dir }
    foreach ($file in $sourceFiles.Keys) { Copy-Pinned $sourceFiles[$file] (Join-Checked $snapshot $file) }
    Copy-Pinned $manifestStream (Join-Path $stage 'approval.json')
    # The independent exact manifest pin is compiled into the binary, along with
    # the model root, runtime source identity and version. No environmental fallback.
    $escapedRoot=$modelRoot.FullName.Replace('\','\\')
    $pins=@(
        '#pragma once',
        ('#define LUMIERE_DUAL_ONNX_MANIFEST_SHA256 "'+$ExpectedManifestSHA256+'"'),
        ('#define LUMIERE_DUAL_ONNX_MANIFEST_BYTES '+$manifestFile.Length),
        ('#define LUMIERE_DUAL_ONNX_BUNDLE_ROOT L"'+$escapedRoot+'"'),
        ('#define LUMIERE_DUAL_ONNX_RUNTIME_COMMIT "'+$m.runtime.sherpaCommit+'"'),
        ('#define LUMIERE_DUAL_ONNX_RUNTIME_GETTER_SHA "'+$m.runtime.reportedGitSHA+'"'),
        ('#define LUMIERE_DUAL_ONNX_RUNTIME_VERSION "'+$m.runtime.sherpaVersion+'"')
    )
    [IO.File]::WriteAllLines((Join-Path $stage 'lumiere_reviewed_dual_onnx_pins.h'),$pins,[Text.Encoding]::ASCII)
    $rc=Join-Path $stage 'voice.rc'; $res=Join-Path $stage 'voice.res'
    $rcApproval=(Join-Path $stage 'approval.json').Replace('\','/')
    [IO.File]::WriteAllLines($rc,@('LANGUAGE 0, 0',('LUMIERE_DUAL_ONNX_APPROVAL_V1 RCDATA "'+$rcApproval+'"')),[Text.Encoding]::ASCII)
    $cmd=Join-Path $snapshot 'scripts\build-windows.cmd'
    & $cmd reviewed-dual-resource $rc $res
    if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $res -PathType Leaf)) { throw 'Reviewed manifest resource compilation failed.' }
    $argsNative=@('-Xcxx','-DLUMIERE_WITH_REVIEWED_DUAL_ONNX=1','-Xcxx',('-I'+$stage),'-Xcxx',('-I'+(Join-Path $bundleRoot.FullName 'include')))
    foreach ($path in @($libs)+$systemLibs+@($res)) { $argsNative+=@('-Xlinker',$path) }
    $argsNative+=@('-Xlinker','/INCLUDE:lumiere_reviewed_dual_onnx_v1_link_guard')
    if (($argsNative -join ' ').Length -gt 6000) { throw 'Use shorter reviewed static paths; never truncate link inputs.' }
    Assert-Offline
    & $cmd build --build-system native --scratch-path $target -c release --jobs 6 --product LumiereWinApp -Xlinker /SUBSYSTEM:WINDOWS -Xlinker /ENTRY:mainCRTStartup @argsNative
    if ($LASTEXITCODE -ne 0) { throw 'GUI build failed.' }
    Assert-Offline
    & $cmd build --build-system native --scratch-path $target -c release --jobs 6 --product lumiere-win @argsNative
    if ($LASTEXITCODE -ne 0) { throw 'CLI build failed.' }
    Assert-Offline
    $out=Join-Path $target 'x86_64-unknown-windows-msvc\release'
    foreach ($binary in @('LumiereWinApp.exe','lumiere-win.exe')) {
        $exe=Join-Path $out $binary
        $observed=@(Read-Imports $exe | ForEach-Object { $_.ToLowerInvariant() })
        $expected=@($m.allowedDirectImports[$binary] | ForEach-Object { $_.ToLowerInvariant() })
        Require-ExactSet $expected $observed "normal and delay imports for $binary"
        Get-FileHash -Algorithm SHA256 -LiteralPath $exe
    }
    # Preserve exact approval bytes and reviewed notices adjacent to output.
    Copy-Pinned $manifestStream (Join-Path $out 'Dual-ONNX-approved-manifest.json')
    foreach ($leaf in @('LICENSE','LICENSE-MIT','LICENSING.md','NOTICE','ASSET-PROVENANCE.md')) { Copy-Pinned $sourceFiles[$leaf] (Join-Checked $out ('Lumiere-licenses/'+$leaf)) }
    foreach ($path in $notices.Keys) { Copy-Pinned $notices[$path] (Join-Checked $out ('Dual-ONNX-runtime-'+$path)) }
    foreach ($entry in @($m.modelEvidence | Where-Object path -Match '(?:LICENSE|CC-BY|Apache-2.0|model-card|provenance)')) {
        $stream=Pin-Entry $modelRoot.FullName $entry 16777216
        Copy-Pinned $stream (Join-Checked $out ('Dual-ONNX-model-notices/'+$entry.path))
    }
    Write-Output "Reviewed build output: $out"
    Write-Output 'Compile and PE imports only. Neither executable nor microphone was opened. Manual integrated QA is still required.'
} finally { foreach ($file in $held) { $file.Dispose() } }