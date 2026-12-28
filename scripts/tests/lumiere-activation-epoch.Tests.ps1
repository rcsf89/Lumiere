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
$shell = Get-Content -LiteralPath (Join-Path $Root 'Sources/LumiereWinApp/main.swift') -Raw
$assembly = Get-Content -LiteralPath (Join-Path $Root 'Sources/LumiereWindows/WindowsSessionAssembly.swift') -Raw
$gate = Get-Content -LiteralPath (Join-Path $Root 'Sources/LumiereWindows/WindowsTrainingAdmission.swift') -Raw
$ticket = Get-Content -LiteralPath (Join-Path $Root 'Sources/LumiereWindows/WindowsExplicitActivationTicket.swift') -Raw
$run = Section $shell 'private func runReal(' 'private func shutdown('
Expect ($ticket.Contains('private let epoch: UInt64') -and $ticket.Contains('private let validate: @Sendable (UInt64) -> Bool') -and $ticket.Contains('public var isCurrent: Bool { validate(epoch) }')) 'The shell epoch must be immutable and validated against its issuer.'
Expect ($shell.Contains('lock.withLock { available && epoch == expected }')) 'The shell mirror must compare its own epoch.'
Expect ((Before $run 'let epoch = existingAssembly.currentEpoch' 'let activation = WindowsExplicitActivationTicket(epoch: epoch)') -and (Before $run 'let activation = WindowsExplicitActivationTicket(epoch: epoch)' 'Task {')) 'Capture the ticket at native admission, not in async work.'
Expect ($run.Contains('gate.acceptsRealWork(ticket) && mirror.acceptsActivation(epoch: expected)')) 'Keep gate lifetime and the shell epoch.'
Expect (([regex]::Matches($run, 'operation == \.stop \|\| \(!Task\.isCancelled && activation\.isCurrent\)')).Count -eq 2) 'Check queued work before and after the lazy actor hop; Stop remains exempt.'
Expect ((Before $run 'slot.obtainForRealWork(admission: activation)' 'await work(session?.assembly, activation)') -and $gate.Contains('guard !closed, (admission?.isCurrent ?? true) else { return nil }')) 'Check pending ticket in actor before factory and before delivery.'
Expect ($gate.Contains('!closed && sessionAvailable && active.contains(ticket.id)') -and $gate.Contains('isCurrentLocked(ticket) && (!ticket.operation.activatesSession || pendingStops.isEmpty)')) 'A closed gate or retired reservation must refuse pending work.'
Expect ($shell.Contains('submitText(text, admission: activation, objectiveAdmission: objectiveAdmission)') -and $shell.Contains('toggleListening(admission: activation)')) 'Pass the shell ticket into text and voice entry.'
Expect ($shell.Contains('runReal(.stop, create: false)')) 'Explicit Stop must never create a session.'
$settings = Section $shell 'case .openSettings(let requestID, let onboarding):' 'case .quitRequested:'
Expect (([regex]::Matches($settings,'guard activation\.isCurrent(?:, let assembly)? else \{ (?:reconcile\(\); )?return false \}')).Count -eq 6) 'Recheck at settings and confirmation closure entry, not as a transaction fence.'
Expect ($settings -match '(?s)await assembly.settingsStateJSON\(\)\s*guard activation.isCurrent else \{ return false \}\s*host.showSettings') 'Do not present delayed settings state when its admission is stale.'

$capture = Section $assembly 'private func activationEpoch(' '/// Clears the microphone'
Expect ((Before $capture 'let snapshot = sessionGate.snapshot' 'admission?.isCurrent') -and (Before $capture 'admission?.isCurrent' 'sessionGate.acceptsActivation(epoch: snapshot.epoch)') -and !$capture.Contains('sessionLock.withLock')) 'Sample assembly epoch before validating mirror; do not hold sessionLock.'
$resume = Section $assembly 'private func resumeAfterExplicitActivation(epoch:' '/// Revoke this coordinator'
Expect (([regex]::Matches($resume,'sessionGate.acceptsActivation\(epoch: epoch\)')).Count -eq 3 -and !$resume.Contains('sessionGate.snapshot')) 'Resume must keep the original epoch instead of sampling another.'
Expect ((Before $resume 'await suspension.value' 'microphone.allowExplicitStart()') -and (Before $resume 'await listening.resumeAfterExplicitActivation()' 'microphone.suspendAndStop()')) 'Keep suspension ordering and cancellation relatch.'
$ensure = Section $assembly 'private func ensureSession(' 'private func currentSession('
Expect ((Before $ensure 'if let expectedActivationEpoch, !sessionGate.acceptsActivation' 'building[id] = boundary') -and (Before $ensure 'expectedActivationEpoch.map { sessionGate.acceptsActivation' 'boundary.activate(vision:')) 'Check the same epoch for building and claiming a coordinator.'
$text = Section $assembly 'public func submitText(' 'public func startListening('
$textEnsure = $text.IndexOf('ensureSession(expectedActivationEpoch: epoch)')
Expect ((Before $text 'activationEpoch(admission: admission)' 'resumeAfterExplicitActivation(epoch: epoch)') -and $textEnsure -ge 0 -and ($text.IndexOf('sessionGate.acceptsActivation(epoch: epoch)', $textEnsure) -gt $textEnsure) -and $text.Contains('sessionResources.boundary.isActive')) 'Do not let old text select a successor after ensure.'
$listen = Section $assembly 'private func startListening(epoch:' 'public func stopListening('
Expect ((Before $listen 'resumeAfterExplicitActivation(epoch: epoch)' 'ensureSession(expectedActivationEpoch: epoch)') -and (Before $listen 'ensureSession(expectedActivationEpoch: epoch)' 'sessionGate.acceptsActivation(epoch: epoch)') -and $listen.Contains('sessionResources?.boundary.isActive == true')) 'Do not let old voice select a successor after ensure.'
$toggle = Section $assembly 'public func toggleListening(' 'public func interrupt('
Expect ($toggle.Contains('activationEpoch(admission: admission)') -and $toggle.Contains('await current.interrupt(source: .ui)') -and !$toggle.Contains('await stopListening()') -and $toggle.Contains('await startListening(epoch: epoch, admission: admission, objectiveAdmission: objectiveAdmission)')) 'Toggle must keep its original epoch and target, not resume or stop a successor.'
Write-Output "PASS $count desktop activation epoch source assertions; no Swift suite or application executed."
