# Static-only regression checks. Uses only PowerShell's built-in text readers;
# it must not import or execute the files being reviewed.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Join-Path $PSScriptRoot '..'
$pack = Get-Content -Raw -LiteralPath (Join-Path $root 'package-windows.ps1')
$iss = Get-Content -Raw -LiteralPath (Join-Path $root 'installer.iss')
function Expect([bool]$Condition, [string]$Reason) { if (-not $Condition) { throw $Reason } }
Expect ($pack -notmatch '(?im)^\s*(?:Remove-Item|rmdir|del|rd)\b') 'Packaging must not delete user directories.'
Expect ($pack -match 'FileAttributes\]::ReparsePoint') 'Reject junctions and links.'
Expect ($pack -match '--scratch-path \$scratch') 'Run must use its own build area.'
Expect ($pack -match 'Unresolved import:') 'Do not assume unknown DLLs are system libraries.'
Expect ($pack -match 'Get-FileHash.*-Algorithm SHA256') 'Require integrity evidence.'
Expect ($iss -match '(?im)^PrivilegesRequired=lowest\s*$') 'The installer requires standard-user installation.'
Expect ($iss -notmatch '(?im)^\[Registry\]\s*$|CurrentVersion\\Run|uninsdeletevalue|^Name: "autostart"') 'Unsigned QA must not modify or remove autostart entries.'
Expect ($iss -match '(?im)^Filename: "\{app\}[^\r\n]+Flags: unchecked nowait postinstall skipifsilent\s*$') 'Opening the app after installation must be opt-in.'
Expect ($iss -match '(?im)^#include PayloadInclude\s*$' -and $iss -notmatch '(?im)^Source:[^\r\n]*\*') 'Payload must be explicitly enumerated.'
Expect ($iss -match '(?im)^Name: "portuguese";.*Portuguese\.isl"\s*$') 'Offer Portuguese (Portugal).'
Expect ($iss -match 'unsigned-dev') 'Unsigned installer must not masquerade as a release.'

# The Windows SDK import library used by the shared history reader maps to an OS DLL.
Expect ($pack -match "'winsqlite3'") 'Recognise Microsoft system SQLite without redistributing it.'

# Source provenance: gate the build and candidate against an approved clean SHA.
Expect ($pack -match '\$ExpectedCommit') 'Expected source revision must be explicit.'
Expect ($pack -match 'status --porcelain=v1.*--ignored=matching') 'Unexpected ignored source changes must be rejected.'
Expect (([regex]::Matches($pack,'(?m)^Assert-ApprovedSource\s*$')).Count -ge 5) 'Recheck source at compiler/installer boundaries.'
$verify = Get-Content -Raw -LiteralPath (Join-Path $root 'verify-windows-candidate.ps1')
Expect ($verify -match '\$ExpectedInstallerSHA256' -and $verify -match '\$ExpectedManifestSHA256') 'Require independent hash inputs.'
Expect ($verify -match 'if \(\$InspectAuthenticode\)' -and $verify -match 'Get-AuthenticodeSignature -LiteralPath') 'Signature inspection must be opt-in and read-only.'
Expect ($verify -notmatch '(?im)\b(?:Invoke-WebRequest|Invoke-RestMethod|Start-Process|Set-AuthenticodeSignature|Import-Certificate)\b') 'Verifier cannot start an installer, download or change trust.'

# Read the actual three basename policies as text. Swift Foundation imports
# _FoundationICU.dll on Windows; that one exact exception must work in the PE
# reader, staging and independent verifier without allowing arbitrary paths.
$basenamePolicies = @(
    [regex]::Match($pack,'\$leaf -cnotmatch ''([^'']+)'''),
    [regex]::Match($pack,'\$Name -notmatch ''([^'']+)''\) \{ throw ''Invalid payload file name\.'),
    [regex]::Match($verify,'\$name -notmatch ''([^'']+)''')
)
foreach ($policy in $basenamePolicies) {
    Expect ($policy.Success) 'Runtime basename policy must be present at every boundary.'
    $pattern = $policy.Groups[1].Value
    Expect ('_FoundationICU.dll' -cmatch $pattern -and '_foundationicu.DLL' -match $pattern) 'Admit the actual Swift ICU import.'
    Expect ('swiftCore.dll' -cmatch $pattern) 'Admit the main runtime.'
    foreach ($invalid in @('_other.dll','_FoundationICU.dll.exe','..\_FoundationICU.dll','C:\_FoundationICU.dll','_FoundationICU.dll:stream','_FoundationICU.dll ')) {
        Expect ($invalid -notmatch $pattern) 'Do not broaden the private leading-underscore exception or accept paths/streams.'
    }
}
foreach ($scriptText in @($pack,$verify)) {
    Expect ($scriptText -match '''swiftCore\.dll'',''Foundation\.dll'',''_FoundationICU\.dll''') 'Require all three Swift runtime members.'
}

# Require the exact repository licence texts and the boundary document referenced
# by NOTICE. Evaluate the actual verifier policy and required set as data only.
$requiredPayload = [regex]::Match($verify,'(?s)foreach \(\$name in @\((?<names>[^)]+)\)\)\s*\{\s*if \(-not \$expected\.Contains\(\$name\)\)')
Expect ($requiredPayload.Success) 'Required payload set must be present in the independent verifier.'
$requiredNames = @([regex]::Matches($requiredPayload.Groups['names'].Value,"'([^']+)'") | ForEach-Object { $_.Groups[1].Value })
$stagePolicy = $basenamePolicies[1].Groups[1].Value
$verifyPolicy = $basenamePolicies[2].Groups[1].Value
foreach ($name in @('LICENSE','LICENSE-MIT','LICENSING.md','NOTICE')) {
    $stageLine = [string]::Format('Stage-File (Join-Path $RepoRoot ''{0}'') ''{0}''',$name)
    Expect ($pack -match ('(?m)^' + [regex]::Escape($stageLine) + '\s*$')) 'Copy each exact project licence/notice from the approved source.'
    Expect ($name -cmatch $stagePolicy -and $name -cmatch $verifyPolicy) 'Both staging and verifier must admit each required project licence/notice basename.'
    Expect ($requiredNames -ccontains $name) 'The independent verifier must reject a missing project licence/notice file.'
}
foreach ($invalid in @('LICENSE-MIT.exe','LICENSING.md.bak','..\LICENSE-MIT','C:\LICENSING.md','LICENSE-MIT:stream','LICENSING.md ')) {
    Expect ($invalid -notmatch $verifyPolicy) 'Do not allow extra or redirected project licence/notice files.'
}
Expect ($pack -match '\[IO\.File\]::Copy\(\$Path,\(Join-Path \$stage \$Name\),\$false\)' -and $pack -match '\$files\.Add\(\$Name\)') 'Copy exact bytes and record each staged project licence/notice name.'
Expect ($pack -match '\$rows = @\(foreach \(\$name in \(\$files \| Sort-Object\)\)' -and $pack -match '\$issLines = @\(foreach \(\$name in \(\$files \| Sort-Object\)\)' -and $pack -match '\$inventory = @\(\$rows\)') 'Include the project licence/notice files in the manifest, installer list and uninstall inventory.'
Expect ($verify -match 'third-party runtime redistribution rights and notices are not verified') 'Do not imply runtime redistribution compliance from staged file hashes.'

# Fresh-only QA installer: no in-place update or deletion of foreign paths.
Expect ($iss -match '(?im)^DefaultDirName=\{localappdata\}\\Programs\\Lumiere-QA\s*$' -and $iss -match '(?im)^DisableDirPage=yes\s*$' -and $iss -match '(?im)^UsePreviousAppDir=no\s*$') 'Destination must be fixed for QA.'
Expect ($iss -match 'CompareText\(NormalPath\(WizardDirValue\), Target\)' -and $iss -match 'not FreshLeaf\(Target\)' -and $iss -match 'DLLGetLastError') 'Guard arbitrary, existing and ambiguous destinations.'
Expect ($iss -match 'InitializeUninstall' -and $iss -match 'PlainDirectoryChain\(Target, True\)' -and $iss -match 'Target \+ ''\\payload-manifest\.json''') 'Refuse uninstall on an unrecognised or redirected path.'
Expect ($iss -notmatch '(?im)^\[(?:UninstallDelete|InstallDelete)\]\s*$|\b(?:DelTree|RegDeleteKeyIncludingSubkeys|RegDeleteValue|DeleteFile)\s*\(') 'No custom deletion of directories, user data or registry values.'
