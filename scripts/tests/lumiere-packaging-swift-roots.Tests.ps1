# Run the two packaging selectors against a synthetic in-memory Swift tree.
# No compiler, build wrapper, SDK, runtime or host installation is invoked.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$scripts = Join-Path $PSScriptRoot '..'
$tokens=$null; $errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $scripts 'package-windows.ps1'),[ref]$tokens,[ref]$errors)
if ($errors.Count) { throw 'Packager does not parse.' }
foreach ($name in @('Find-SingleSwiftMarker','Get-PackagingSwiftRuntime')) {
    $def=@($ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$false))
    if ($def.Count -ne 1) { throw "Missing or duplicate resolver: $name" }
    . ([scriptblock]::Create($def[0].Extent.Text))
}
# Lock the current wrapper's three discovery predicates and its PATH branch.
$cmd=Get-Content -LiteralPath (Join-Path $scripts 'build-windows.cmd')
$expected=@(
    'for /d %%V in ("%LOCALAPPDATA%\Programs\Swift\Toolchains\*") do if exist "%%V\usr\bin\swift.exe" set "SWIFT_BIN=%%V\usr\bin"',
    'for /d %%V in ("%LOCALAPPDATA%\Programs\Swift\Runtimes\*") do if exist "%%V\usr\bin\Foundation.dll" set "SWIFT_RT=%%V\usr\bin"',
    'for /d %%V in ("%LOCALAPPDATA%\Programs\Swift\Platforms\*") do if exist "%%V\Windows.platform\Developer\SDKs\Windows.sdk" set "SDKROOT=%%V\Windows.platform\Developer\SDKs\Windows.sdk\"'
)
$actual=@($cmd | Where-Object { $_ -like 'for /d *' })
if (($actual -join '|') -cne ($expected -join '|') -or
    $cmd -cnotcontains 'if not exist "%LOCALAPPDATA%\Programs\Swift\Toolchains" (' -or
    $cmd -cnotcontains '  where swift.exe >nul 2>nul' -or
    $cmd -cnotcontains '  if not errorlevel 1 if defined SDKROOT set "USE_PATH_SWIFT=1"' -or
    $cmd -cnotcontains 'if defined USE_PATH_SWIFT goto :swift_ready') { throw 'Review changed wrapper discovery.' }
$src=$ast.Extent.Text
$call=$src.IndexOf('$runtime = Get-PackagingSwiftRuntime (Join-Path $env:LOCALAPPDATA ''Programs\Swift'')')
if ($call -le $src.IndexOf('$vs = Find-VSRoot') -or $call -ge $src.IndexOf('$build = Ensure-PlainChild') -or
    $src.IndexOf('& $scriptPath build') -lt $src.IndexOf('$build = Ensure-PlainChild')) { throw 'Unexpected selection order.' }

$base='C:\synthetic\Swift'
$groups=@('Toolchains','Platforms','Runtimes')
$markers=@('usr\bin\swift.exe','Windows.platform\Developer\SDKs\Windows.sdk','usr\bin\Foundation.dll')
function Assert-PlainPath([string]$Path) {
    if ($Path -ceq $missing) { throw 'synthetic missing root' }
    if ($Path -ceq $link) { throw 'synthetic reparse' }
}
function Get-ChildItem([string]$LiteralPath,[switch]$Directory,[switch]$Force,[string]$ErrorAction) {
    if (!$Directory -or !$Force -or $ErrorAction -cne 'Stop' -or !$dirs.ContainsKey($LiteralPath)) {throw 'unexpected tree enumeration'}
    $dirs[$LiteralPath]
}
function Get-Item([string]$LiteralPath,[switch]$Force,[string]$ErrorAction) {
    if (!$Force -or $ErrorAction -cne 'Stop') {throw 'unexpected marker probe'}
    if ($LiteralPath -ceq $unreadable) { throw [UnauthorizedAccessException]::new('synthetic denied') }
    if (!$items.ContainsKey($LiteralPath)) {throw [System.Management.Automation.ItemNotFoundException]::new('synthetic absent')}
    $items[$LiteralPath]
}
function Make-Tree([int[]]$Counts) {
    $script:dirs=@{}; $script:items=@{}
    for ($g=0;$g -lt 3;$g++) {
        $path=Join-Path $base $groups[$g]
        $script:dirs[$path]=@(for ($i=0;$i -le $Counts[$g];$i++) {
            $version=Join-Path $path ("name{0}-{1}" -f $g,$i)
            # Entry zero has no evidence: the wrapper ignores it too.
            if ($i -gt 0) {
                $m=Join-Path $version $markers[$g]
                $script:items[$m]=[pscustomobject]@{FullName=$m; PSIsContainer=($g -eq 1)}
            }
            [pscustomobject]@{FullName=$version;Attributes=[IO.FileAttributes]::Directory}
        })
    }
}
function Check-Result([string]$ExpectedError) {
    $why=''; $result=$null
    try { $result=Get-PackagingSwiftRuntime $base } catch { $why=$_.Exception.Message }
    if ($why -cne $ExpectedError) {throw "Unexpected outcome: '$why', expected '$ExpectedError'"}
    if ($ExpectedError -and $null -ne $result) {throw 'Partial selection on refusal'}
    if (!$ExpectedError -and $result -ine (Join-Path $base 'Runtimes\name2-1\usr\bin')) {throw 'Wrong staged runtime'}
}
$missing=$link=$unreadable=''
$matrix=0
foreach ($c in 0..2) {foreach ($s in 0..2) {foreach ($r in 0..2) {
    Make-Tree @($c,$s,$r)
    $why=if ($c -eq 1 -and $s -eq 1 -and $r -eq 1) {''} else {'Expected exactly one local Swift match per compiler, SDK and runtime on the clean packaging image.'}
    Check-Result $why
    $matrix++
}}}
Make-Tree @(1,1,1)
$missing=Join-Path $base 'Toolchains'; Check-Result 'synthetic missing root'; $missing=''
$edge=1
foreach ($g in 0..2) {
    $root=Join-Path $base $groups[$g]; $v=$dirs[$root][1]; $m=Join-Path $v.FullName $markers[$g]
    $items[$m].PSIsContainer=!$items[$m].PSIsContainer
    Check-Result 'Unexpected type or hidden/system Swift installation entry.'; $edge++
    $items[$m].PSIsContainer=!$items[$m].PSIsContainer
    foreach ($attr in @([IO.FileAttributes]::Hidden,[IO.FileAttributes]::System)) {
        $v.Attributes=[IO.FileAttributes]::Directory -bor $attr
        Check-Result 'Unexpected type or hidden/system Swift installation entry.'; $edge++
    }
    $v.Attributes=[IO.FileAttributes]::Directory
    foreach ($bad in @($v.FullName,$m)) { $link=$bad; Check-Result 'synthetic reparse'; $edge++ }; $link=''
    $unreadable=$m; Check-Result 'synthetic denied'; $edge++; $unreadable=''
}
Check-Result ''; $edge++
if ($matrix -ne 27 -or $edge -ne 20) {throw 'Unexpected fixture count.'}
Write-Output '27 inventories (1 accepted, 26 refused) and 20 marker/path checks passed; no Swift or packaging tools were run.'
