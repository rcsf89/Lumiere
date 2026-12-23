# Future static-only regression checks. Uses only PowerShell's built-in text readers;
# it must not import or execute the files being reviewed. Not run during source review.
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
Expect ($iss -match '(?im)^Name: "autostart";[^\r\n]*Flags: unchecked\s*$') 'Autostart must be opt-in.'
Expect ($iss -match '(?im)^Filename: "\{app\}[^\r\n]+Flags: unchecked nowait postinstall skipifsilent\s*$') 'Opening the app after installation must be opt-in.'
Expect ($iss -match '(?im)^#include PayloadInclude\s*$' -and $iss -notmatch '(?im)^Source:[^\r\n]*\*') 'Payload must be explicitly enumerated.'
Expect ($iss -match '(?im)^Name: "portuguese";.*Portuguese\.isl"\s*$') 'Offer Portuguese (Portugal).'
Expect ($iss -match 'unsigned-dev') 'Unsigned installer must not masquerade as a release.'

# The Windows SDK import library used by the shared history reader maps to an OS DLL.
Expect ($pack -match "'winsqlite3'") 'Recognise Microsoft system SQLite without redistributing it.'
