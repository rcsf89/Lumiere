# Source-level handoff checks complement the executable synthetic gate test.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
function Source([string]$name) { Get-Content -Raw -LiteralPath (Join-Path $root $name) }
$n=0
function Check([bool]$value,[string]$why) { if(!$value){throw $why};$script:n++ }
$main=Source 'Sources/LumiereWinApp/main.swift'
$hostUI=Source 'Sources/LumiereWindows/WindowsOverlay.swift'
$native=Source 'Sources/CWinNative/win_ui.cpp'
$header=Source 'Sources/CWinNative/include/lumiere_win_native.h'
$dialog=Source 'Sources/CWinNative/lumiere_microphone_dialog.h'
Check ($main -match '(?s)guard let ticket = admission.beginReal\(operation\) else \{ (?:onRejection\?\(\); )?return \}.*?host.microphoneCheckAction\(true\).*?Task \{ \[slot = realSession, gate = admission, host = self.host\] in\s*defer \{ host.microphoneCheckAction\(false\) \}.*?guard await gate.waitForEarlierStops') 'Acquire only after real admission; every async exit releases.'
Check (([regex]::Matches($main,'host.microphoneCheckAction\(true\)')).Count -eq 1 -and ([regex]::Matches($main,'host.microphoneCheckAction\(false\)')).Count -eq 1) 'Exactly one retained lease pair.'
Check ($native -match '(?s)void fireAction\([^\r\n]*\{.*?MicrophoneActionFence admission\(fences \? engine->micGate : nullptr\);.*?endMicrophoneCheck\(engine,.*?engine->callback\(') 'Native temporary fence spans cancellation and synchronous Swift callback.'
Check ($header.Contains('void lumiere_win_ui_microphone_check_action(void* handle, int begin);') -and $native.Contains('void lumiere_win_ui_microphone_check_action(void* handle,int begin)') -and $hostUI.Contains('lumiere_win_ui_microphone_check_action($0, begin ? 1 : 0)')) 'C/Swift ABI and balanced call pair agree.'
Check ($dialog -match '(?s)void endMicrophoneCheck\(.*?MicrophoneActionFence fence\(e->micGate\);.*?e->micGesture.clear\(\);.*?meter->stop=true') 'Every test end retires the grant before stopping the worker.'
Check ($dialog -match '(?s)auto result=DefSubclassProc\(hwnd,msg,wp,lp\);\s*if \(approved\) beginMicrophoneCheck\(e,grant\);') 'Mouse-up carries the same approved grant across default dispatch.'
Check ($dialog -match '(?s)void beginMicrophoneCheck\(UiEngine\* e,const MicrophoneGrant& grant\).*?if \(!microphoneGrantReady\(e,grant\)\) return;.*?const auto idx=SendMessageW\(combo,CB_GETCURSEL,0,0\);\s*if \(!microphoneGrantReady\(e,grant\)\) return;.*?e->micIDs\[idx\]!=grant.endpoint.*?lumiereStartMicrophoneMeter\(e->micGate,grant.endpoint,grant.epoch\)') 'Do not restart with a refreshed endpoint or epoch after Win32 reentrancy.'
Write-Output "PASS $n native/Swift microphone handoff source checks. No application or microphone executed."