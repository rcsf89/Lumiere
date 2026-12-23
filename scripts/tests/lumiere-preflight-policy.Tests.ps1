# Static source checks only. Written for a future authorised QA validation;
# do not import, dot-source or execute the preflight or the packaging scripts.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Join-Path $PSScriptRoot '..'
$preflight = Get-Content -Raw -LiteralPath (Join-Path $root 'qa-preflight-windows.ps1')
$template = Get-Content -Raw -LiteralPath (Join-Path $root '..\docs\lumiere\g1-pins.template.json') | ConvertFrom-Json
function Expect([bool]$Condition, [string]$Reason) { if (-not $Condition) { throw $Reason } }
Expect ($template.reviewed -eq $false -and $null -eq $template.approvedCommit) 'The template is not reviewed or authorised.'
Expect (@($template.installedPins | Where-Object { $null -ne $_.sha256 }).Count -eq 0) 'Do not invent observed installed-file hashes.'
Expect (@($template.media | Where-Object { $null -eq $_.evidence }).Count -eq @($template.media).Count) 'No acquired media is verified yet.'
Expect ($preflight -match '\$ExpectedManifestSHA256' -and $preflight -match 'Get-FileHash.*-Algorithm SHA256') 'Independent manifest and file hashes are required.'
Expect ($preflight -match 'Get-NetAdapter' -and $preflight -match 'Get-NetRoute' -and $preflight -match 'IsLoopback') 'Check local network state without making an external request.'
Expect ($preflight -match 'FileVersionInfo' -and $preflight -match 'Choose-OneVersion') 'Read embedded tool versions and reject ambiguous paths.'
Expect ($preflight -match 'default-no-whisper' -and $preflight -match 'LUMIERE_WITH_REVIEWED_WHISPER') 'First G1 must not enable an unreviewed speech backend.'
Expect ($preflight -notmatch '(?im)\b(?:Invoke-WebRequest|Invoke-RestMethod|Start-Process|Start-BitsTransfer|Invoke-Expression|Install-Module|Set-ExecutionPolicy|Set-AuthenticodeSignature)\b') 'Preflight cannot download, execute installers, or change trust.'
Expect ($preflight -notmatch '(?m)^\s*[&.]\s+\$') 'Do not invoke tools dynamically or dot-source an input.'
Expect ($preflight -match 'detached clone' -and $preflight -match 'reparse' ) 'Keep source checkout and file scope checks.'
