# Offline tests: invented bytes, a fake package and a tiny inert process.
# Never opens Lumiere.exe from a stage or installed directory.
[CmdletBinding()]
param([string]$ScratchRoot = [IO.Path]::GetTempPath())
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
. (Join-Path $root 'package-probe-functions.ps1')
$n = 0
function Pass([bool]$value, [string]$name) { if (-not $value) { throw "FAILED: $name" }; $script:n++ }
function Reject([scriptblock]$body, [string]$name, [string]$message = '.') {
    $caught = $false
    try { $null = & $body } catch { if ($_.Exception.Message -notmatch $message) { throw }; $caught = $true }
    Pass $caught $name
}
$rev = 'a' * 40
$version = '0.1.0-qa'
function Receipt {
    ([ordered]@{ schemaVersion=1; mode='package-startup'; version=$version; revision=$rev; checks=[ordered]@{
        localSwiftCore=$true; localFoundation=$true; fixtureGeometry=$true; fixturePCM=$true
    }; exitCode=0 }) | ConvertTo-Json -Depth 4 -Compress
}
$good = Receipt
Pass ((Assert-ProbeResult $false 0 $good $version $rev).revision -ceq $rev) 'Structured success'
Reject { Assert-ProbeResult $true 0 $good $version $rev } 'Timeout is fatal'
Reject { Assert-ProbeResult $false 7 $good $version $rev } 'Exit is fatal'
Reject { Assert-ProbeResult $false 0 '' $version $rev } 'Missing report is fatal'
Reject { Assert-ProbeResult $false 0 ('x' * 4097) $version $rev } 'Oversized report'
Reject { Assert-ProbeResult $false 0 ('[' + $good + ']') $version $rev } 'Wrapped array'
Reject { Assert-ProbeResult $false 0 '{' $version $rev } 'Malformed report'
Reject { Assert-ProbeResult $false 0 $good '0.0.0' $rev } 'Expected version'
Reject { Assert-ProbeResult $false 0 $good $version ('b'*40) } 'Expected revision'
foreach ($mutation in @(
    @('"schemaVersion":1','"schemaVersion":"1"'), @('"exitCode":0','"exitCode":false'),
    @('"fixturePCM":true','"fixturePCM":false'), @('"fixturePCM":true','"fixturePCM":"true"'),
    @('"localSwiftCore":true,',''), @('"localSwiftCore":true,','"other":true,'),
    @('"package-startup"','"other"'), @('"exitCode":0','"exitCode":1,"exitCode":0'),
    @('"schemaVersion":1','"SchemaVersion":1'), @('"fixturePCM":true','"fixturePCM":false,"fixturePCM":true')
)) {
    $bad = $good.Replace($mutation[0],$mutation[1])
    if ($bad -ceq $good) { throw 'Broken test mutation' }
    Reject { Assert-ProbeResult $false 0 $bad $version $rev } 'Reject altered receipt'
}
# Check the actual Swift dispatch boundary, not just the observer.
$main = Get-Content -Raw -LiteralPath (Join-Path $root '..\Sources\LumiereWinApp\main.swift')
$entry = $main.IndexOf('PackageStartupProbe.runIfRequested(CommandLine.arguments)')
Pass ($entry -ge 0 -and $entry -lt $main.IndexOf('enablePerMonitorV2DPIAwareness()') -and $entry -lt $main.IndexOf('CreateMutexW(')) 'Before DPI and mutex'
Pass ($main -match 'if let result = PackageStartupProbe\.runIfRequested\(CommandLine\.arguments\) \{\s+exit\(result\)') 'Diagnostic exit before desktop'
$pkg = Get-Content -Raw -LiteralPath (Join-Path $root 'package-windows.ps1')
Pass ($pkg -notmatch 'test-windows-package-startup|--qa-self-test') 'No app launch added to packager'
$runner = Join-Path $root 'test-windows-package-startup.ps1'
Reject { & $runner -Phase Staging -Installer 'unused' -StageDirectory 'unused' -ExpectedCommit $rev -ExpectedVersion $version -ExpectedManifestSHA256 ('0'*64) -ExpectedInstallerSHA256 ('0'*64) } 'No execution without dedicated approval' 'explicit approval'
$scratch = (Get-PlainProbeItem $ScratchRoot).FullName
$leaf = 'lumiere-probe-fixture-' + [guid]::NewGuid().ToString('N')
$temp = Join-Path $scratch $leaf
$null = New-Item -ItemType Directory -Path $temp -ErrorAction Stop
try {
    $target = Join-Path $temp 'synthetic-installed'
    $stage = Join-Path $temp 'synthetic-stage'
    $null = [IO.Directory]::CreateDirectory($target)
    $null = [IO.Directory]::CreateDirectory($stage)
    $rows = foreach ($name in @('Lumiere.exe','swiftCore.dll','Foundation.dll','_FoundationICU.dll','AppIcon.ico','LICENSE','LICENSE-MIT','LICENSING.md','NOTICE')) {
        $path = Join-Path $stage $name
        [IO.File]::WriteAllText($path,'not an executable; fixture bytes')
        [ordered]@{ name=$name; bytes=(Get-Item -LiteralPath $path).Length; sha256=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash }
    }
    $manifestPath = Join-Path $stage 'payload-manifest.json'
    $m = [ordered]@{ schemaVersion=1; product='fixture'; version=$version; sourceHead=$rev; architecture='x64'; channel='unsigned-development'; payload=@($rows) }
    [IO.File]::WriteAllText($manifestPath, ($m | ConvertTo-Json -Depth 5))
    $installer = Join-Path $temp "Lumiere-Setup-$version-x64-unsigned-dev.exe"
    [IO.File]::WriteAllText($installer, 'not an installer')
    $verify = Join-Path $root 'verify-windows-candidate.ps1'
    $params = @{ Installer=$installer; StageDirectory=$stage; ExpectedCommit=$rev; ExpectedInstallerSHA256=(Get-FileHash $installer).Hash; ExpectedManifestSHA256=(Get-FileHash $manifestPath).Hash }
    & $verify @params
    Pass $true 'Actual read-only integrity verifier accepts synthetic complete bytes'
    foreach ($f in Get-ChildItem -LiteralPath $stage -File) {
        if ($f.Name -ine 'swiftCore.dll') { [IO.File]::Copy($f.FullName,(Join-Path $target $f.Name)) }
    }
    foreach ($f in @('unins000.dat','unins000.exe')) { [IO.File]::WriteAllText((Join-Path $target $f), 'inert') }
    Reject { Assert-ProbeInstalledCopy $stage $target } 'Missing mandatory DLL is rejected in synthetic install (nothing real removed)' 'Missing installed payload member: swiftCore'
    [IO.File]::Copy((Join-Path $stage 'swiftCore.dll'),(Join-Path $target 'swiftCore.dll'))
    Assert-ProbeInstalledCopy $stage $target
    Pass $true 'Installed/staged inventories match'
    [IO.File]::WriteAllText((Join-Path $target 'Foundation.dll'),'other bytes')
    Reject { Assert-ProbeInstalledCopy $stage $target } 'Changed installed DLL'
    [IO.File]::Copy((Join-Path $stage 'Foundation.dll'),(Join-Path $target 'Foundation.dll'),$true)
    [IO.File]::WriteAllText((Join-Path $target 'unexpected.dll'),'inert')
    Reject { Assert-ProbeInstalledCopy $stage $target } 'Extra installed DLL'
    # Drop the DLL only in a freshly generated throwaway reference. Never
    # rename/remove anything in an actual installation or candidate stage.
    [IO.File]::Move((Join-Path $stage 'swiftCore.dll'),(Join-Path $temp 'fixture-held.dll'))
    Reject { & $verify @params } 'Actual verifier blocks a missing required staging DLL before launch' 'swiftCore'
    # Run only this independently compiled toy; neither package exe above is executable.
    $compiler = Join-Path ([Environment]::GetFolderPath('Windows')) 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    $toy = Join-Path $temp 'PackageProbeProcessFixture.exe'
    & $compiler /nologo /target:exe "/out:$toy" (Join-Path $PSScriptRoot 'fixtures\package-probe-process.cs')
    if ($LASTEXITCODE -ne 0 -or -not [IO.File]::Exists($toy)) { throw 'Failed to compile isolated process fixture.' }
    $mode = Join-Path $temp 'fixture-mode.txt'
    [IO.File]::WriteAllText($mode,'ok')
    $r = Invoke-PackageProbeProcess $toy 5
    Pass ($r.ExitCode -eq 0 -and $r.Report -ceq 'fixture') 'Actual redirected stdout'
    [IO.File]::WriteAllText($mode,'exit')
    Reject { Invoke-PackageProbeProcess $toy 5 } 'Actual failure status' 'exit 7'
    [IO.File]::WriteAllText($mode,'silent')
    $r = Invoke-PackageProbeProcess $toy 5
    Reject { Assert-ProbeResult $false $r.ExitCode $r.Report $version $rev } 'Silent process exit zero is not success'
    [IO.File]::WriteAllText($mode,'noisy')
    Reject { Invoke-PackageProbeProcess $toy 2 } 'Excessive process output fails' 'Oversized|timed out'
    [IO.File]::WriteAllText($mode,'hang')
    Reject { Invoke-PackageProbeProcess $toy 1 } 'Actual child timeout and reap' 'timed out'
    # Exclusive open also detects a still-mapped toy image after timeout.
    $exclusive = [IO.File]::Open($toy,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
    $exclusive.Dispose()
    Pass $true 'Fixture executable can be opened exclusively after deadline'
} finally {
    $verified = (Get-PlainProbeItem $temp).FullName
    if ([IO.Path]::GetFileName($verified) -cne $leaf -or
        [IO.Path]::GetDirectoryName($verified).TrimEnd('\') -ine $scratch.TrimEnd('\')) { throw 'Unsafe fixture cleanup refused.' }
    Remove-Item -LiteralPath $verified -Recurse -Force -ErrorAction Stop
}
Write-Output "PASS $n package-startup QA checks. Synthetic data/process only, no real app/installer, desktop, microphone or network."
