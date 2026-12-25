# Windows-only synthetic resolver matrix: no setup script, compiler, installer or
# real tool discovery is run. Read the one reviewed function definition from the
# packager and replace its file probes with an in-memory installation catalogue.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Join-Path $PSScriptRoot '..'
$pack = Join-Path $root 'package-windows.ps1'
$tokens = $null; $errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile($pack,[ref]$tokens,[ref]$errors)
if ($errors.Count) { throw 'Packager does not parse.' }
$defs = @($ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Find-VSRoot'}, $false))
if ($defs.Count -ne 1) { throw 'Expected one packager VS resolver.' }
. ([scriptblock]::Create($defs[0].Extent.Text))
function Test-VS64SetupPresent([string]$Root) { return $installed.Contains($Root) }
function Require-PlainFile([string]$Path) {
    if ($Path -ine (Join-Path $expected 'VC\Auxiliary\Build\vcvars64.bat')) { throw 'unexpected final validation target' }
    $script:checks++
}
$pf = $env:ProgramFiles; $pf86 = ${env:ProgramFiles(x86)}
if (!$pf -or !$pf86 -or $pf -ieq $pf86) { throw 'Matrix requires distinct 64-bit Windows Program Files roots.' }
# Model only the five exact vcvars probes in the reviewed standalone wrapper.
$cmd = Get-Content -LiteralPath (Join-Path $root 'build-windows.cmd')
$probes = @($cmd | Where-Object { $_ -match '(?i)^if .*set "VCVARS=' })
$pattern = '^(?<next>if not defined VCVARS )?if exist "(?<v>%(?<base>ProgramFiles(?:\(x86\))?)%\\Microsoft Visual Studio\\2022\\(?<ed>BuildTools|Community|Enterprise|Professional)\\VC\\Auxiliary\\Build\\vcvars64\.bat)" set "VCVARS=\k<v>"$'
$wrapper = @(for ($n = 0; $n -lt $probes.Count; $n++) {
    $m = [regex]::Match($probes[$n], $pattern, 'IgnoreCase')
    if (!$m.Success -or $m.Groups['next'].Success -ne ($n -gt 0)) { throw 'Review changed wrapper discovery semantics.' }
    $base = if ($m.Groups['base'].Value -eq 'ProgramFiles') { $pf } else { $pf86 }
    Join-Path $base ('Microsoft Visual Studio\2022\' + $m.Groups['ed'].Value)
})
if ($wrapper.Count -ne 5 -or @($wrapper | Sort-Object -Unique).Count -ne 5) { throw 'Review changed wrapper layouts.' }
$roots = @(foreach ($base in @($pf86,$pf)) { foreach ($ed in @('BuildTools','Community','Professional','Enterprise')) {
    Join-Path $base ('Microsoft Visual Studio\2022\' + $ed)
} })
$accepted = 0; $refused = 0; $script:checks = 0
for ($mask = 0; $mask -lt 256; $mask++) {
    $installed = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    for ($i = 0; $i -lt 8; $i++) { if ($mask -band (1 -shl $i)) { [void]$installed.Add($roots[$i]) } }
    $expected = $wrapper | Where-Object { $installed.Contains($_) } | Select-Object -First 1
    $shouldAccept = $installed.Count -eq 1 -and $null -ne $expected
    $result = $null; $why = $null
    try { $result = Find-VSRoot } catch { $why = $_.Exception.Message }
    if ($shouldAccept) {
        if ($why -or $result -ine $expected) { throw "Wrong selection for mask ${mask}: $why" }
        $accepted++
    } else {
        $reason = if ($installed.Count -ne 1) { 'Expected exactly one VS 2022 x64 setup in the clean packaging image.' } else { 'The sole VS 2022 installation is not supported by the build wrapper.' }
        if ($why -cne $reason -or $null -ne $result) { throw "Wrong refusal for mask ${mask}: $why" }
        $refused++
    }
}
if ($accepted -ne 5 -or $refused -ne 251 -or $script:checks -ne 5) { throw 'Unexpected matrix totals.' }
$source = $ast.Extent.Text
if ($source.IndexOf('$vs = Find-VSRoot') -lt 0 -or $source.IndexOf('$build = Ensure-PlainChild') -le $source.IndexOf('$vs = Find-VSRoot') -or $source.IndexOf('& $scriptPath build') -le $source.IndexOf('$build = Ensure-PlainChild')) { throw 'VS selection must precede staging and build.' }
Write-Output '256 synthetic VS layouts checked: 5 accepted, 251 refused; no build or installation run.'
