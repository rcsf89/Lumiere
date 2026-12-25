# Source-level contract for the dormant Whisper C++20 UTF-8 prompt.
# No SDK, weights, audio capture, decoder or provider is invoked.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Join-Path $PSScriptRoot '../..'
$cpp = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $root 'Sources/CWinNative/lumiere_offline_whisper.cpp')
$cpp = [regex]::Replace($cpp, '//[^\r\n]*', '')
$manifest = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $root 'Package.swift')
$checks = 0
function Expect([bool]$Pass, [string]$Message) {
    if (!$Pass) { throw $Message }
    $script:checks++
}
Expect ($manifest -match 'cxxLanguageStandard:\s*\.cxx20') 'The package must retain its C++20 language standard.'
$prompt = [regex]::Match($cpp,'params\.initial_prompt\s*=\s*reinterpret_cast<const char\*>\(u8"([^"]+)"\);')
Expect $prompt.Success 'Whisper C API must read UTF-8 bytes through const char*, not directly assign char8_t*.'
Expect ($prompt.Groups[1].Value -ceq "Portugu$([char]0xea)s de Portugal: ecr$([char]0xe3), ficheiro, separador, rato, telem$([char]0xf3)vel.") 'Preserve the exact Portugal orthographic hint.'
Expect (([regex]::Matches($cpp,'params\.initial_prompt\s*=')).Count -eq 1) 'No alternate prompt assignment or dynamic path.'
Expect ($cpp -match '(?s)params\.language = "pt";\s*params\.detect_language = false;\s*params\.translate = false;\s*params\.no_context = true;') 'Preserve explicit Portuguese transcription without cross-request context.'
Expect ($cpp -match '(?s)#if defined\(LUMIERE_WITH_REVIEWED_WHISPER\).+?#else\s*extern "C" int lumiere_win_whisper_compiled\(void\) \{ return 0; \}') 'The default product still refuses the unreviewed runtime.'
Write-Output ("PASS {0} dormant Whisper UTF-8 C API source checks; no SDK or inference exercised." -f $checks)
