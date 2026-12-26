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
$gate = Get-Content -LiteralPath (Join-Path $Root 'Sources/LumiereWindows/WindowsTrainingAdmission.swift') -Raw
$shell = Get-Content -LiteralPath (Join-Path $Root 'Sources/LumiereWinApp/main.swift') -Raw
$assembly = Get-Content -LiteralPath (Join-Path $Root 'Sources/LumiereWindows/WindowsSessionAssembly.swift') -Raw
$begin = Section $gate 'public func beginReal(' 'public func acceptsRealWork('
Expect ($gate.Contains('fileprivate var activatesSession: Bool { self == .task || self == .voice }') -and $gate.Contains('fileprivate let stopEpoch: UInt64')) 'Only old text and voice tickets carry an immutable Stop fence.'
Expect ($begin -match '(?s)if operation == \.stop \{.*?stopEpoch &\+= 1\s*pendingStops.insert\(id\)\s*withdrawn = takeWaitingActivationsLocked\(\)\s*\}') 'Stop invalidates synchronously and records pending interrupt.'
Expect ((Before $begin 'stopEpoch &+= 1' 'voiceAtAdmission: voiceReservation, stopEpoch: stopEpoch') -and $begin.Contains('guard sessionAvailable || operation == .stop else')) 'New tickets get later epoch; unavailable Stop remains admitted.'
Expect ($gate.Contains('&& (!ticket.operation.activatesSession || ticket.stopEpoch == stopEpoch)') -and $gate.Contains('isCurrentLocked(ticket) && (!ticket.operation.activatesSession || pendingStops.isEmpty)')) 'Old activation and new activation while Stop pending both refuse slot entry.'
$wait = Section $gate 'public func waitForEarlierStops(' 'internal var waitingActivationCount:'
Expect ((Before $wait 'guard ticket.operation.activatesSession else { return true }' 'withTaskCancellationHandler') -and $wait.Contains('guard !Task.isCancelled, isCurrentLocked(ticket) else { return false }')) 'Settings, confirmations and Stop never wait; cancelled/stale activation never parks.'
Expect ((Before $wait 'if pendingStops.isEmpty { return true }' 'waitingActivations[ticket.id] = ActivationWaiter') -and $wait.Contains('guard waitingActivations[ticket.id] == nil else { return false }')) 'Park a fresh activation once, only while earlier Stop is pending.'
Expect ($wait -match '(?s)waitingActivations\[ticket.id\] = ActivationWaiter.*?return nil\s*\}\s*if let immediate \{ pending.resume\(returning: immediate\) \}') 'Immediate continuation completion occurs outside the lock.'
Expect ($wait -match '(?s)let withdrawn = lock.withLock \{ \(\) -> ActivationWaiter\? in.*?guard waitingActivations\[ticket.id\]\?\.waitID == waitID else \{ return nil \}\s*return waitingActivations.removeValue\(forKey: ticket.id\)\s*\}\s*withdrawn\?\.continuation.resume\(returning: false\)') 'Cancellation owns and removes only its own unique wait id, outside lock.'
Expect ($wait.Contains('return accepted && !Task.isCancelled')) 'A cancelled task cannot proceed just because completion won its continuation race.'
$finish = Section $gate 'public func finishReal(' 'public func beginTrainingCheck('
Expect ($finish.Contains('pendingStops.remove(ticket.id)') -and (Before $finish 'if pendingStops.isEmpty' 'for waiter in takeWaitingActivationsLocked()') -and $finish.Contains('isCurrentLocked(waiter.ticket)')) 'Only final completed Stop releases still-current waiters.'
Expect ($finish -match 'return ready\s*\}.*?for \(waiter, accepted\) in ready' -or $finish -match '(?s)return ready\s*\}.*?for \(waiter, accepted\) in ready') 'Resume collected continuations after releasing lock.'
Expect ($finish.Contains('if voiceStopped, voiceReservation == ticket.voiceAtAdmission') -and $finish.Contains('voiceReservation = nil')) 'Old Stop cannot clear a later voice reservation.'
$availability = Section $gate 'public func setSessionAvailable(' 'public func beginReal('
$close = Section $gate 'public func close()' 'public enum WindowsTrainingPresentation'
Expect ($availability.Contains('return takeWaitingActivationsLocked()') -and $close.Contains('return takeWaitingActivationsLocked()') -and $availability.Contains('resume(returning: false)') -and $close.Contains('resume(returning: false)')) 'WTS unavailability and close drop pending starts and wake waiting tasks.'
$run = Section $shell 'private func runReal(' 'private func shutdown('
Expect ((Before $run 'await gate.waitForEarlierStops(ticket)' 'slot.obtainForRealWork(admission: activation)') -and (Before $run 'slot.obtainForRealWork(admission: activation)' 'await work(session?.assembly, activation)') -and ([regex]::Matches($run,'operation == \.stop \|\| \(!Task\.isCancelled && activation\.isCurrent\)')).Count -eq 2) 'Wait before lookup and recheck same admission after actor hop.'
Expect ($shell.Contains('runReal(.stop, create: false)')) 'Stop never creates a lazy assembly.'
$text = Section $assembly 'public func submitText(' 'public func startListening('
$voice = Section $assembly 'private func startListening(epoch:' 'public func stopListening('
Expect ($text -match '(?s)await ensureSession\(expectedActivationEpoch: epoch\)\s*guard admission\?\.isCurrent \?\? true else \{ return \}' -and $voice -match '(?s)await ensureSession\(expectedActivationEpoch: epoch\)\s*guard admission\?\.isCurrent \?\? true else \{ return \}') 'Recheck admission after ensure outside sessionLock.'
$toggle = Section $assembly 'public func toggleListening(' 'public func interrupt('
Expect ($toggle.Contains('await startListening(epoch: epoch, admission: admission, objectiveAdmission: objectiveAdmission)') -and $toggle.Contains('guard (admission?.isCurrent ?? true),') -and $toggle.Contains('await current.interrupt(source: .ui)')) 'Voice toggle carries original admission and target.'
Write-Output "PASS $count queued Stop source assertions; no Swift suite or application executed."
