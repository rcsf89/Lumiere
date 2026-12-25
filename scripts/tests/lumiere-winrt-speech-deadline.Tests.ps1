# Source-level shared WinRT speech polling deadline. No voice or endpoint opened.
# https://learn.microsoft.com/en-us/uwp/api/windows.storage.streams.datareader.loadasync
# https://learn.microsoft.com/en-us/archive/msdn-magazine/2018/june/c-effective-async-with-coroutines-and-c-winrt
# This does not claim synchronous driver calls can be interrupted.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Join-Path $PSScriptRoot '../..'
$cpp = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $root 'Sources/CWinNative/lumiere_winrt_voice.cpp')
$cpp = [regex]::Replace($cpp, '//[^\r\n]*', '')
$checks = 0
function Expect([bool]$Pass, [string]$Message) {
    if (!$Pass) { throw $Message }
    $script:checks++
}
Expect ($cpp -match 'using SpeechClock = std::chrono::steady_clock;') 'Use a monotonic clock.'
Expect (([regex]::Matches($cpp, 'SpeechClock::now\(\) \+ std::chrono::seconds\(45\)')).Count -eq 1) 'Never grant a fresh polling period to each read.'
Expect ($cpp -match '(?s)int speechStopReason\(.+?if \(cancelled && cancelled\(context\)\) return 4;\s*return SpeechClock::now\(\) >= deadline \? 2 : 0;') 'Cancellation wins over timeout and keeps the existing return convention.'
Expect ($cpp -match '(?s)auto resultOf\(const Op& op, SpeechClock::time_point deadline,.+?const int reason = speechStopReason\(deadline, cancelled, context\);\s*if \(reason\) \{\s*try \{ op.Cancel\(\); \} catch \(\.\.\.\) \{\}\s*if \(reason == 4\) throw hresult_canceled\(\);\s*throw hresult_error\(HRESULT_FROM_WIN32\(ERROR_TIMEOUT\)\);\s*\}\s*if \(op.Status\(\) != AsyncStatus::Started\) return op.GetResults\(\);') 'Check stop before results; best-effort Cancel must not hide cancellation.'
Expect ($cpp -match '(?s)const auto deadline = SpeechClock::now\(\) \+ std::chrono::seconds\(45\);\s*auto stream = resultOf\(synth.SynthesizeTextToStreamAsync\(to_hstring\(text\)\), deadline, cancelled, context\);\s*if \(const int reason = speechStopReason\(deadline, cancelled, context\)\) return reason;') 'Synthesis and subsequent reads share the same deadline.'
Expect ($cpp -match '(?s)while \(used < size\) \{\s*if \(const int reason = speechStopReason\(deadline, cancelled, context\)\) return reason;.+?resultOf\(reader.LoadAsync\(part\), deadline, cancelled, context\);') 'Check budget before launching or polling any further read.'
Expect ($cpp -match '(?s)if \(!got \|\| got > part\) return 2;\s*reader.ReadBytes\(.+?used \+= got;') 'Preserve bounds and reject truncated data.'
Expect ($cpp -match '(?s)if \(const int reason = speechStopReason\(deadline, cancelled, context\)\) return reason;\s*if \(!wavePCM\(data, samples, count, rate\)\) return 2;\s*if \(const int reason = speechStopReason\(deadline, cancelled, context\)\) \{\s*std::free\(\*samples\);\s*\*samples = nullptr; \*count = 0; \*rate = 0;\s*return reason;\s*\}\s*return 0;') 'Do not expose decoded PCM when stopping during conversion.'
Expect ($cpp -match '(?s)if \(!isPortugal\(actual\) \|\| taggedID\(actual\) != selectedID\) return 3;.+?catch \(const winrt::hresult_canceled&\) \{ return 4; \}') 'Exact Portugal voice and cancellation statuses remain enforced.'
Write-Output ("PASS {0} WinRT speech deadline source checks; no voice or endpoint exercised." -f $checks)
