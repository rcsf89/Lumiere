# Source-level WASAPI capture continuity contract. No audio device/model is opened.
# https://learn.microsoft.com/en-us/windows/win32/api/audioclient/ne-audioclient-_audclnt_bufferflags
# https://learn.microsoft.com/en-us/windows/win32/api/audioclient/nf-audioclient-iaudiocaptureclient-getbuffer
# Hardware glitch injection and end-to-end voice error handling remain Windows QA.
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
$swift = Source 'Sources/LumiereWindows/WindowsAudio.swift'
$pipeline = Source 'Sources/LumiereRuntime/Voice/VoicePipeline.swift'
$contract = Section $cpp 'constexpr bool capturePacketInvalid(' 'struct AudioInputState'
$capture = Section $cpp 'void captureOnOwner(' 'DWORD WINAPI audioInputThreadProc('
$errorCallback = Section $swift 'private static let errorCallback:' 'public final class WindowsAudioOutput:'
$failure = Section $pipeline 'private func handleListeningFailure(' 'private func tearDownListening('
Expect ($contract -match 'previousPacket && \(flags & AUDCLNT_BUFFERFLAGS_DATA_DISCONTINUITY\)') 'Reject gaps after a preceding packet; do not reject normal start markers.'
Expect ($contract -match '!hasData && !\(flags & AUDCLNT_BUFFERFLAGS_SILENT\)') 'Missing data is not silence by default.'
Expect (($contract -match 'AUDCLNT_BUFFERFLAGS_TIMESTAMP_ERROR') -and (([regex]::Matches($contract,'static_assert\(')).Count -eq 7)) 'Retain compile-time examples of flags, silence, missing data and first packet.'
Expect ($capture -match '(?s)bool previousPacket = false;\s*while') 'Continuity starts per each newly opened capture.'
Expect ($capture -match '(?s)if \(hr == AUDCLNT_S_BUFFER_EMPTY\) \{ Sleep\(5\); continue; \}.+?if \(capturePacketInvalid\(previousPacket, data != nullptr, flags\)\)') 'No packet is not a gap; check actual packets.'
Expect ($capture -match '(?s)if \(capturePacketInvalid\(.+?\)\) \{\s*if \(FAILED\(capture->ReleaseBuffer\(0\)\)\) state.fail\(9,.+?else state.fail\(11,.+?break;\s*\}.+?pcm.resize') 'Release unread packet and end capture before copying or forwarding the invalid samples.'
Expect ($capture -match '(?s)if \(!\(flags & AUDCLNT_BUFFERFLAGS_SILENT\)\) std::memcpy\(.+?else std::fill\(pcm.begin\(\), pcm.end\(\), 0\);') 'Preserve valid digital silence and never fabricate silence from unknown contents.'
Expect ($capture -match '(?s)if \(FAILED\(capture->ReleaseBuffer\(frames\)\)\) \{ state.fail\(9,.+?break; \}\s*previousPacket = true;.+?state.onChunk\(') 'Release successful packets before the callback and establish continuity.'
Expect ($errorCallback -match '(?s)if code == 11 \{\s*box.chunks.finish\(throwing: LumiereError.providerUnavailable\(\s*"A captura de som foi interrompida. Repete o pedido ou escreve-o."\s*\)\)') 'Report a retryable capture interruption in PT-PT.'
Expect ($failure -match '(?s)guard listenGeneration == generation, isListening else \{ return \}\s*listenGeneration &\+= 1.+?await dependencies.audioInput.stop\(\)\s*await failedSession.cancel\(\)') 'Existing failure path invalidates the generation and cancels recognition.'
Write-Output ("PASS {0} WASAPI capture-continuity source checks; no endpoint or model exercised." -f $checks)
