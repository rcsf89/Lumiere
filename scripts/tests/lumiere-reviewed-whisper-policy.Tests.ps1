# Static source checks only. Written for a future authorised reviewed-Whisper
# validation; do not import, dot-source or execute the build scripts.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Join-Path $PSScriptRoot '..'
$repoRoot = Join-Path $root '..'
function Expect([bool]$Condition, [string]$Reason) { if (-not $Condition) { throw $Reason } }

# 1. Default tree safety: normal builds and templates must not activate Whisper.
$package = Get-Content -Raw -LiteralPath (Join-Path $repoRoot 'Package.swift')
Expect ($package -notmatch 'LUMIERE_WITH_REVIEWED_WHISPER' -and $package -notmatch 'LUMIERE_WHISPER_') 'Default Package.swift must not contain LUMIERE_WITH_REVIEWED_WHISPER or LUMIERE_WHISPER_ definitions.'

$template = Get-Content -Raw -LiteralPath (Join-Path $repoRoot 'docs\lumiere\whisper-approval-manifest.template.json') | ConvertFrom-Json
Expect ($template.review.approved -eq $false) 'The Whisper approval manifest template must remain unapproved.'
Expect ($null -eq $template.engine.sha256 -and $null -eq $template.engine.bytes) 'The Whisper approval manifest template must not invent engine sha256 or byte size.'
Expect (@($template.ggmlLibraries).Count -eq 0) 'The Whisper approval manifest template must leave ggmlLibraries empty.'

# 2. Windows build wrapper checks: explicit delegation and intact default pass-through.
$buildCmd = Get-Content -Raw -LiteralPath (Join-Path $root 'build-windows.cmd')
Expect ($buildCmd -match '(?i)reviewed-whisper' -and $buildCmd -match '(?i)build-reviewed-whisper-windows\.ps1' -and $buildCmd -match '(?i)-ExpectedManifestSHA256') 'build-windows.cmd must handle reviewed-whisper and delegate to build-reviewed-whisper-windows.ps1 with -ExpectedManifestSHA256.'
Expect ($buildCmd -match '(?im)^\s*swift\s+%\*\s*$') 'build-windows.cmd must preserve default swift %* pass-through for normal builds.'

# 3. Reviewed Whisper build script static policy checks.
$reviewed = Get-Content -Raw -LiteralPath (Join-Path $root 'build-reviewed-whisper-windows.ps1')
Expect ($reviewed -match '\$ExpectedManifestSHA256' -and $reviewed -match '\$Bundle' -and $reviewed -match '\$ReviewedManifest' -and $reviewed -match '\$ExpectedCommit') 'Reviewed Whisper build script must require -ExpectedManifestSHA256, -Bundle, -ReviewedManifest, and -ExpectedCommit.'
Expect ($reviewed -match '\[switch\]\s*\$Build') 'Reviewed Whisper build script must keep -Build as an optional switch (verify-only by default).'
Expect ($reviewed -match 'ReparsePoint') 'Reviewed Whisper build script must reject links, junctions, and reparse points.'
Expect ($reviewed -match 'Get-NetAdapter' -and $reviewed -match 'Get-NetRoute' -and $reviewed -match 'IsLoopback') 'Reviewed Whisper build script must enforce offline local network checks.'
Expect ($reviewed -match 'status --porcelain=v1' -and $reviewed -match '\$ExpectedCommit') 'Reviewed Whisper build script must verify a clean git checkout against $ExpectedCommit.'
Expect ($reviewed -match 'lumiere-whisper-v1' -and $reviewed -match 'windows-x64' -and $reviewed -match 'v1\.7\.6' -and $reviewed -match 'a8d002cfd879315632a579e73f0148d06959de36') 'Reviewed Whisper build script must pin ABI, architecture, release, and upstream source commit.'
Expect ($reviewed -match '60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe' -and $reviewed -match '147951465' -and $reviewed -match '(?:65536|64\s*\*\s*1024)') 'Reviewed Whisper build script must pin model SHA-256, exact model size, and 64 KiB manifest limit.'
Expect ($reviewed -match '!<arch>' -or $reviewed -match '0x21.*0x3[cC].*0x61.*0x72.*0x63.*0x68.*0x3[eE]') 'Reviewed Whisper build script must verify COFF archive magic (!<arch>) for static libraries.'
Expect ($reviewed -match 'LUMIERE_WHISPER_APPROVAL_V1' -and $reviewed -match 'LUMIERE_WHISPER_MODEL_V1' -and $reviewed -match 'RCDATA' -and $reviewed -match 'LANGUAGE\s+0,\s*0') 'Reviewed Whisper build script must embed LUMIERE_WHISPER_APPROVAL_V1 and LUMIERE_WHISPER_MODEL_V1 as language-neutral RCDATA.'
Expect ($reviewed -match 'LUMIERE_WITH_REVIEWED_WHISPER' -and $reviewed -match 'LUMIERE_WHISPER_MODEL_BYTES' -and $reviewed -match 'LUMIERE_WHISPER_MODEL_SHA256' -and $reviewed -match 'LUMIERE_WHISPER_MANIFEST_SHA256' -and $reviewed -match '(?i)bcrypt\.lib') 'Reviewed Whisper build script must pass reviewed Whisper compile definitions and bcrypt.lib.'
Expect ($reviewed -match '0x8664' -and $reviewed -match '0x0*20[bB]' -and $reviewed -match '(?i)import' -and $reviewed -match '(?i)delay') 'Reviewed Whisper build script must inspect x64 PE32+ direct and delay-load imports.'
Expect ($reviewed -notmatch '(?im)\b(?:Invoke-WebRequest|Invoke-RestMethod|Start-BitsTransfer|Invoke-Expression|Set-AuthenticodeSignature)\b') 'Reviewed Whisper build script must not download, run dynamic expressions, or sign binaries.'
Expect ($reviewed -notmatch '(?im)(?:^|[;&|{])\s*(?:Remove-Item|rmdir|del|rd)\b') 'Reviewed Whisper build script must not delete arbitrary user directories.'

Write-Output 'Reviewed Whisper policy checks passed.'
