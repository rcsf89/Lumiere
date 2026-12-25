param([string]$Root = (Split-Path (Split-Path $PSScriptRoot)))
$ErrorActionPreference = 'Stop'
$count = 0
function Expect([bool]$Condition, [string]$Message) {
    if (!$Condition) { throw $Message }
    $script:count++
}
function Section([string]$Source, [string]$Start, [string]$End) {
    $i = $Source.IndexOf($Start)
    if ($i -lt 0) { throw "Missing $Start" }
    $j = $Source.IndexOf($End, $i + $Start.Length)
    if ($j -lt 0) { throw "Missing $End" }
    $Source.Substring($i, $j - $i)
}
function Before([string]$Source, [string]$First, [string]$Second) {
    $a = $Source.IndexOf($First); $b = $Source.IndexOf($Second)
    return ($a -ge 0 -and $b -gt $a)
}
# Source only; the pure C++ fixture exercises the shared lifetime helper
# separately, without creating an OS hook or reading real target data.
$native=Get-Content -LiteralPath (Join-Path $Root 'Sources/CWinUIA/uia.cpp') -Raw
$header=Get-Content -LiteralPath (Join-Path $Root 'Sources/CWinUIA/include/lumiere_uia.h') -Raw
$lifetime=Get-Content -LiteralPath (Join-Path $Root 'Sources/CWinUIA/uia_event_lifetime.h') -Raw
$swift=Get-Content -LiteralPath (Join-Path $Root 'Sources/LumiereWindows/WindowsAccessibilityReader.swift') -Raw
$start=Section $native 'void* lumiere_uia_events_start(' 'void lumiere_uia_events_stop('
$stop=Section $native 'void lumiere_uia_events_stop(' 'void lumiere_uia_free('
$worker=Section $native 'DWORD WINAPI uiEventThreadProc(' '// No locks span a COM call.'
$callback=Section $native 'void CALLBACK uiEventProc(' 'DWORD WINAPI uiEventThreadProc('
Expect ($header.Contains('lumiere_uia_event_release_context release_context') -and $header.Contains('stop consumes that handle once')) 'C ABI explicitly transfers retain and consumes caller handle once.'
Expect ($lifetime.Contains('if (release_) release_(context_);') -and $lifetime.Contains('other.release_=nullptr;') -and $lifetime.Contains('ContextOwner(const ContextOwner&)=delete;')) 'Context owner is move-only and releases exactly once.'
Expect ((Before $start 'ContextOwner ownedContext(context,release_context);' 'if (!callback') -and (Before $start '(void)eventRegistry();' 'std::make_shared<UiEventWatcher>')) 'Even invalid callback or registry allocation failure is covered by local ownership.'
Expect ($start.Contains('auto caller=std::make_unique<UiEventOwner>(watcher);') -and $start.Contains('auto worker=std::make_unique<UiEventOwner>(watcher);') -and (Before $start 'auto* workerContext=worker.release();' 'CreateThread(') -and $start.Contains('delete workerContext;')) 'Worker independently retains state before launch and failed creation releases that reference.'
Expect ($worker.Contains('std::unique_ptr<UiEventOwner> ownership(static_cast<UiEventOwner*>(param));') -and $worker.Contains('return 0; // the worker owner releases only after cleanup')) 'Installing worker retains state through its cleanup.'
Expect ($start -match '(?s)if \(WaitForSingleObject\(watcher->readyEvent,5000\)!=WAIT_OBJECT_0.*?requestWatcherStop\(\*watcher\);\s*return nullptr;' -and [regex]::Matches($start,'WaitForSingleObject\(').Count -eq 1) 'Failed/timed-out startup asks worker to stop, with no second join.'
Expect ($native -match 'void requestWatcherStop\(UiEventWatcher& watcher\) \{\s*watcher.lifetime.requestStop\(\);\s*if \(watcher.stopEvent\) SetEvent\(watcher.stopEvent\);') 'Close callback admission before signaling the worker.'
Expect ($worker.Contains('MsgWaitForMultipleObjectsEx(') -and $worker.Contains('QS_ALLINPUT,MWMO_INPUTAVAILABLE') -and $worker -match 'while \(watcher->lifetime.admitsCallback\(\) &&\s*PeekMessageW\(&message,nullptr,0,0,PM_REMOVE\)\) \{\s*if \(!watcher->lifetime.admitsCallback\(\)\) break;') 'Persistent stop event and per-message checks replace a losable posted quit.'
Expect ((Before $worker 'registry.watchers.erase(watcher->hookObjectRange)' 'UnhookWinEvent(watcher->hookObjectRange)') -and $stop -notmatch 'UnhookWinEvent|PostThreadMessage|TerminateThread') 'Only installing worker removes registry/hook entries; no forced termination.'
Expect ($native.Contains('static auto* registry=new WatcherRegistry;') -and $worker.Contains('registry.watchers.erase(watcher->hookForeground)')) 'Process-lifetime registry is created once and worker removes its entries on exit.'
Expect ($stop.Contains('std::unique_ptr<UiEventOwner> caller') -and $stop.Contains('GetCurrentThreadId()!=watcher.threadId') -and $stop.Contains('WaitForSingleObject(watcher.thread,5000)!=WAIT_OBJECT_0') -and $stop -notmatch 'delete |CloseHandle\(') 'Bounded stop cannot join its own callback or free live worker state after timeout.'
Expect ($callback -match 'if \(!watcher->lifetime.admitsCallback\(\)\) return;\s*watcher->callback\(' -and $callback.Contains('nullptr,watcher->lifetime.context()')) 'Final callback admission check; the worker-owned context remains live and no runtime id is requested.'
Expect ($worker.Contains('WINEVENT_OUTOFCONTEXT | WINEVENT_SKIPOWNPROCESS') -and $worker.Contains('idProcess,0,flags') -and $worker -notmatch 'CoInitialize|CoUninitialize') 'Event targets and flags are unchanged, and no COM apartment is introduced.'
$box=$swift.Substring($swift.IndexOf('private final class ChangeEventBox'))
$swiftStart=Section $box 'func start(targetPid:' 'private static let releaseContext'
Expect ((Before $swiftStart 'guard lock.withLock({ !terminated })' 'Unmanaged.passRetained(self)') -and $swiftStart.Contains('Self.callback, context, Self.releaseContext') -and $swiftStart.Contains('if terminated { return started }') -and $swiftStart.Contains('lumiere_uia_events_stop(orphaned)') -and $swiftStart.Contains('if started == nil { continuation.finish() }')) 'Swift transfers a retain, stops unpublished orphans and finishes failed streams.'
$terminate=$box.Substring($box.IndexOf('func terminate()'))
Expect ($terminate.Contains('self.handle = nil') -and $terminate -match '(?s)return current\s*\}\s*if let handle \{\s*lumiere_uia_events_stop\(handle\)' -and $terminate -notmatch 'Unmanaged|\.release\(') 'Termination consumes handle under lock, stops outside lock, does not release native retain.'
$deliver=Section $box 'private func deliver(' 'private func appRef('
Expect ($deliver.Contains('guard lock.withLock({ !terminated }), !isOwnWindow(pid)') -and (Before $deliver 'guard lock.withLock({ !terminated }) else { return }' 'continuation.yield(')) 'Swift drops terminated events without holding its lock across yield.'
Expect ([regex]::Matches($box,'\.fromOpaque\(context\)\.release\(\)').Count -eq 1) 'Native release callback is the sole Swift release path.'
Write-Output "PASS $count WinEvent lifetime source assertions; no live hook or UIA call made."
