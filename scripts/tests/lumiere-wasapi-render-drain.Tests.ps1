# Source-level contract for a render device that fails during the final queue drain.
# https://learn.microsoft.com/en-us/windows/win32/coreaudio/recovering-from-an-invalid-device-error
# https://learn.microsoft.com/en-us/windows/win32/api/audioclient/nf-audioclient-iaudioclient-getcurrentpadding
# No endpoint is opened; real USB removal, UI feedback and acoustic completion
# remain QA checks. This only verifies propagation and fail-closed cleanup.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Join-Path $PSScriptRoot '../..'
function Source([string]$Path) {
    $text = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $root $Path)
    [regex]::Replace($text, '//[^\r\n]*', '')
}
function Section([string]$Text, [string]$From, [string]$To) {
    $begin = $Text.IndexOf($From, [StringComparison]::Ordinal)
    $end = $Text.IndexOf($To, [StringComparison]::Ordinal)
    if ($begin -lt 0 -or $end -le $begin) { throw "Missing source boundaries: $From -> $To" }
    $Text.Substring($begin, $end - $begin)
}
$checks = 0
function Expect([bool]$Pass, [string]$Message) {
    if (!$Pass) { throw $Message }
    $script:checks++
}
$cpp = Source 'Sources/CWinNative/audio.cpp'
$header = Source 'Sources/CWinNative/include/lumiere_win_native.h'
$swift = Source 'Sources/LumiereWindows/WindowsAudio.swift'
$drain = Section $cpp 'static int outputDrainOnOwner(' 'static void outputStopOnOwner('
$entry = Section $cpp 'int lumiere_win_audio_output_drain(' 'void lumiere_win_audio_output_stop('
$output = Section $swift 'public final class WindowsAudioOutput:' 'private final class WindowsSpeechCancellation:'
Expect ($header -match 'int lumiere_win_audio_output_drain\(void\* handle\);') 'Drain status must cross the C boundary.'
Expect ($drain -match 'if \(!state\) return -1;') 'Reject invalid handle.'
Expect ($drain -match 'if \(FAILED\(state->client->GetCurrentPadding\(&padding\)\)\) return -1;') 'Never swallow an endpoint failure.'
Expect ($drain -match 'if \(std::chrono::steady_clock::now\(\) >= deadline\) return -1;') 'An undrained timed-out packet is a failure.'
Expect ($drain -match '(?s)if \(padding == 0\) \{.+?if \(state->stop\.load\(.+?return 0;\s*if \(FAILED\(state->client->GetCurrentPadding\(&padding\)\) \|\| padding != 0\) return -1;\s*return 1;') 'Success only after an uninterrupted, verified empty queue and tail.'
Expect ($drain -match '(?s)\}\s*return 0;\s*\} catch \(\.\.\.\) \{\s*return -1;') 'Stop exits with a distinct result; exceptions are failures.'
Expect ($entry -match '(?s)if \(!out\) return -1;\s*return out->lane.invoke\(\[&\]\{ return outputDrainOnOwner\(out->device\); \}\);\s*\} catch \(\.\.\.\) \{ return -1; \}') 'Forward status on the COM owner lane.'
Expect ($output -match '(?s)let result = lumiere_win_audio_output_drain\(opened\)\s*guard result == 1 else \{\s*if Task.isCancelled \|\| lock.withLock\(\{ slot.interrupted \}\) \{ return \}\s*throw LumiereError.system\(operation: "audio.output.drain", code: result\)\s*\}\s*lock.withLock \{\s*if current === slot, !slot.interrupted \{ slot.drained = true \}') 'Only a successful drain marks the current slot as drained; intentional cancellation is not a failure.'
Expect ($output -match '(?s)defer \{.+?if !slot.drained && !slot.interrupted \{ echoCanceller\?\.resetForDeviceOrSessionChange\(\) \}.+?if let mine \{ lumiere_win_audio_output_close\(mine\) \}') 'An unconfirmed tail resets echo state and closes its invalid endpoint.'
Expect (([regex]::Matches($output,'lumiere_win_audio_output_open\(')).Count -eq 1) 'No immediate endpoint reopening or old-tail replay.'
Write-Output ("PASS {0} WASAPI render-drain source checks; no endpoint exercised." -f $checks)
