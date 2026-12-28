param([string]$Root = (Split-Path (Split-Path $PSScriptRoot)))
$ErrorActionPreference = 'Stop'
$count = 0
function Check([bool]$ok, [string]$why) {
    if (!$ok) { throw "FAIL: $why" }
    $script:count++
}
function ReadSource([string]$path) { [IO.File]::ReadAllText((Join-Path $Root $path)) }
$c = ReadSource 'Sources/CWinNative/win_ui.cpp'
$h = ReadSource 'Sources/CWinNative/include/lumiere_win_native.h'
$s = ReadSource 'Sources/LumiereWindows/WindowsOverlay.swift'
$m = ReadSource 'Sources/LumiereWinApp/main.swift'
$a = ReadSource 'Sources/LumiereWindows/WindowsSessionAssembly.swift'
$r = ReadSource 'Sources/LumiereRuntime/Loop/SessionCoordinator.swift'
Check ($c -match '(?s)actionId == 1 \|\| actionId == 5 \|\| actionId == 6\) fenceObjective\(engine\);.*const auto ticket = engine->sessionAvailable \? engine->objective.admitText\(\) : 0;.*engine->callback\(actionId, admitted.c_str\(\), engine->callbackContext\)') 'Mint or revoke on native UI thread before caller is notified.'
Check ($s.Contains('String(ticket) == prefix') -and $m.Contains('submitText(text, admission: activation, objectiveAdmission: objectiveAdmission)')) 'Keep original canonical native ticket across shell submission.'
Check ($a -match '(?s)await session.runTurn\(transcript: transcript,\s*objectiveAdmission: objectiveAdmission.flatMap') 'Forward admission, never sample a new ticket.'
Check ($r.Contains('activeObjectiveAdmission = transcript.origin == .typed') -and $r.Contains('objectiveProgress(.began, turnID: turnID)')) 'A managed typed turn retains its original ticket.'
Check ($r -match '(?s)if let id = activeTurnID \{ objectiveProgress\(\.invalidated, turnID: id\) \}\s*activeObjectiveAdmission = nil') 'Generation replacement revokes old presentation.'
Check ($r -match '(?s)activeTurnClock\?\.keepNoticeOrAnswer == false \{\s*if activeObjectiveAdmission != nil, overlay is any ObjectiveProgressDisplaying \{\s*objectiveProgress\(\.completedLocally, turnID: id\)') 'Only existing guarded terminal acknowledgement can emit completion.'
Check ($h.Contains('const char* turn_uuid, unsigned long long admission') -and $c.Contains('e->objective.accept(phase, admission, id)')) 'Both ticket and identity reach native reducer.'
Check ($c.Contains('if (!e->sessionAvailable) return;') -and $c -match '(?s)if \(!available\) \{\s*fenceObjective\(e\);') 'Session loss revokes before any old queued event can be adopted.'
Check ($c.Contains('if (!e || state_code == 8) return;') -and $s -notmatch 'overlayShow\(stateCode: 8\)' -and ([regex]::Matches($c,'showOverlayState\(e, 8,')).Count -eq 1) 'No generic or duplicate path to a local completion pulse.'
$cat = ReadSource 'Sources/CWinNative/lumiere_interface_catalog.h'
Check ($c.Contains('(e->showObjective || e->pillState == 8)') -and $c.Contains('case 8: return uiText("0be593cb641650ec");') -and $cat.Contains('{"0be593cb641650ec", {L"A\u00e7\u00e3o local conclu\u00edda"')) 'Toggle never turns completion into a claim of overall success.'
$v = ReadSource 'Sources/LumiereRuntime/Voice/VoicePipeline.swift'
$t = ReadSource 'Sources/LumiereCore/Model/Conversation.swift'
Check ($c.Contains('approvalMessageSourceAllowed(true)') -and $c.Contains('fireAction(e,6,"direct-gesture")') -and $c.Contains('std::strcmp(payload,"direct-gesture")==0')) 'Physical microphone button can issue a voice ticket; generic toggle cannot.'
Check ($m.Contains('toggleListening(admission: activation, objectiveAdmission: ticket)') -and $s.Contains('ticket == 0 ? .invocationVoiceToggle : .admittedVoiceToggle(ticket)')) 'Programmatic toggle never reconstructs an admission.'
Check ($v.Contains('result.localVoiceCaptureID = objectiveCaptureID') -and $r.Contains('pending.captureID == sourceID') -and $r.Contains('if transcript.isFinal { listeningObjective = nil }')) 'Stream provenance is replaced in the pipeline and consumed only on matching final.'
Check ($t.Contains('public var localVoiceCaptureID: UUID? = nil') -and !$t.Contains('forKey: .localVoiceCaptureID')) 'Capture ID is not archived.'
Check ($r.Contains('voiceObjective.flatMap { $0.generation == activeTurnGeneration') -and $r.Contains('handleTranscript(transcript, captured: false)')) 'Direct or stale transcripts cannot borrow voice admission.'
Check ($c.Contains('scrollTurn==e->objective.turn') -and $r.Contains('continuousRunGeneration == activeTurnGeneration') -and $r.Contains('veto.permits(action, in: currentObservation?.snapshot.windowCaptureIdentity)')) 'Directional veto is task/window scoped, not dictation or a follow-up command.'
Check ($c.Contains('answerView==e->answerViewVersion') -and $c.Contains('GetTickCount64()<answerUntil') -and $c.Contains('hideAnswer(engine); // no old reply')) 'Visual reread never resurfaces an expired, replaced or dismissed answer.'
Write-Output "PASS $count objective progress transport source assertions; no Swift suite or desktop execution."
