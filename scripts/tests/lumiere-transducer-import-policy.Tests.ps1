# Source-only tests for the reviewed Windows static transducer's import policy.
# Never import or execute the build script or any speech model/library.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Join-Path $PSScriptRoot '..'
$source = Get-Content -Raw -LiteralPath (Join-Path $root 'build-reviewed-transducer-windows.ps1')
function Expect([bool]$Condition, [string]$Reason) { if (!$Condition) { throw $Reason } }

# Read the two actual grammar patterns from the source rather than inventing
# an independent one. ICU basename is a Swift exception, not an engine DLL.
$policies = @(
    [regex]::Match($source,'\$leaf -cnotmatch ''([^'']+)'''),
    [regex]::Match($source,'\$name -notmatch ''([^'']+)''')
)
foreach ($policy in $policies) {
    Expect ($policy.Success) 'Import policy missing.'
    $pattern = $policy.Groups[1].Value
    Expect ('_FoundationICU.dll' -cmatch $pattern -and '_foundationicu.DLL' -match $pattern) 'Admit exact known Swift ICU basename.'
    Expect ('swiftCore.dll' -match $pattern) 'Keep ordinary Swift basenames.'
    foreach ($invalid in @('_other.dll','_FoundationICU.dll.exe','..\_FoundationICU.dll','C:\_FoundationICU.dll','_FoundationICU.dll:stream','_FoundationICU.dll ')) {
        Expect ($invalid -notmatch $pattern) 'Keep rejection of unrelated underscore names and path-like entries.'
    }
}
Expect ($source -match '\$name -match ''sherpa\|onnx\|cuda\|cudnn\|nvinfer\|directml\|openvino''') 'Engine/model DLL exclusions stay in force.'
Expect ($source -match 'if \(!\$expectedImports.Contains\(\$name\)\) \{ throw "Unexpected direct PE import:') 'Every actual import still requires explicit approval.'
Expect ($source -match 'foreach \(\$name in @\(\$m.allowedDirectImports\)\)' -and $source -match 'Pin-File \$manifestFile.FullName \$manifestFile.Length \$ExpectedManifestSHA256') 'Only the independently pinned reviewed manifest supplies approved names.'
Expect ($source -match '\$m.noDynamicPlugins -isnot \[bool\]' -and $source -match 'Only pinned headers, static COFF archives and licence texts') 'Bundle remains static with no external engine plug-ins.'
Expect ($source -notmatch '\$expectedImports.Add\([''"]_FoundationICU\.dll') 'Never preapprove ICU by injecting it into the set.'
