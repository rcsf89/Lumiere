# Source-level WASAPI render-start contract. No audio device, app or provider is opened.
# Microsoft's documented render order:
# https://learn.microsoft.com/en-us/windows/win32/api/audioclient/nf-audioclient-iaudioclient-start
# https://learn.microsoft.com/en-us/windows/win32/coreaudio/rendering-a-stream
# Windows QA still needs to listen to a short first word, repeat a long utterance
# across packet boundaries, and cancel before/during the first sound.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Join-Path $PSScriptRoot '../..'
$cpp = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $root 'Sources/CWinNative/audio.cpp')
# Comments do not satisfy call-order checks.
$cpp = [regex]::Replace($cpp, '//[^\r\n]*', '')
$checks = 0

function Section([string]$From, [string]$To) {
    $begin = $cpp.IndexOf($From, [StringComparison]::Ordinal)
    $end = $cpp.IndexOf($To, [StringComparison]::Ordinal)
    if ($begin -lt 0 -or $end -le $begin) { throw "Missing source boundaries: $From -> $To" }
    $cpp.Substring($begin, $end - $begin)
}
function Expect([bool]$Pass, [string]$Message) {
    if (!$Pass) { throw $Message }
    $script:checks++
}
$open = Section 'static void* outputOpenOnOwner(' 'static int outputWriteOnOwner('
$write = Section 'static int outputWriteOnOwner(' 'static void outputDrainOnOwner('
$drain = Section 'static void outputDrainOnOwner(' 'static void outputStopOnOwner('
$stop = Section 'static void outputStopOnOwner(' 'static void outputCloseOnOwner('
Expect ($cpp -match 'bool started\s*=\s*false;') 'New render devices must not be marked running.'
Expect ($open -notmatch '->Start\(') 'Opening output must not start an empty render clock.'
Expect ($write -match 'if \(sample_count == 0\) return 0;') 'Empty writes must not start rendering.'
Expect ($write -match '(?s)render->GetBuffer\(.+?std::memcpy\(dest,.+?if \(FAILED\(state->render->ReleaseBuffer\(.+?return -1;\s*if \(!state->started\) \{\s*if \(state->stop\.load\(.+?return -1;\s*if \(FAILED\(state->client->Start\(\)\)\)') 'Submit real PCM, then check for cancellation before the first Start.'
Expect (([regex]::Matches($write, 'client->Start\(')).Count -eq 1) 'There must be only one Start call site in the writer.'
Expect ($write -match '(?s)if \(FAILED\(state->client->Start\(\)\)\) \{\s*state->stop\.store\(true,.+?return -1;\s*\}\s*state->started = true;\s*\}\s*producedFrames \+=') 'A failed start must disable future writes; advance only after success.'
Expect ($drain -match 'if \(!state \|\| !state->started\) return;') 'A client that never started must not wait for drain.'
Expect ($stop -match '(?s)if \(state->started\) state->client->Stop\(\);\s*state->client->Reset\(\);\s*state->started = false;') 'Reset must also discard queued audio in an unstarted client.'
Write-Output ("PASS {0} WASAPI render-start source checks; hardware playback not exercised." -f $checks)
