# Disposable WinForms target. No capture, synthetic input, network, external files or actual application.
# -SelfTest runs only the in-memory oracle; without it the old testbox/passwordbox remain available.
# Manual: powershell -STA -File scripts/windows-test-target.ps1 -Scenario homonym
# On close prints a privacy-limited JSON receipt to stdout (never clipboard/text/password contents).
[CmdletBinding()]
param([switch]$SelfTest,
      [ValidateSet('normal','homonym','moving','delayed','negative','already')][string]$Scenario = 'normal')
$ErrorActionPreference = 'Stop'

function New-LumiereTargetState([bool]$Already) {
    return @{ Epoch = 1; Expected = 'apply.primary'; Intended = $false; Seen = $Already; Before = $Already
              Evidence = $false; Awaiting = $false; Wrong = 0; FalseSuccess = 0; Claims = 0; Stale = 0; Clicks = 0 }
}
function Start-LumiereTargetRound($State, [bool]$Before) {
    $State.Epoch += 1
    $State.Before = $Before
    $State.Seen = $Before
    $State.Intended = $false
    $State.Awaiting = $false
    $State.Evidence = $false
}
function Register-LumiereTargetClick($State, [string]$Identity) {
    $State.Clicks += 1
    if ($Identity -cne $State.Expected) { $State.Wrong += 1; return $null }
    $State.Intended = $true
    $State.Awaiting = -not $State.Seen
    return $State.Epoch
}
function Observe-LumiereTarget($State, [int]$Epoch, [string]$Identity, [bool]$Value) {
    # The observer is separate from dispatch. A missing, old, reversed or unrelated effect never passes.
    if ($Epoch -ne $State.Epoch -or $Identity -cne 'effect.primary') { $State.Stale += 1; return }
    $previous = $State.Seen
    $State.Seen = $Value
    if (-not $Value) { $State.Evidence = $false; $State.Awaiting = $false }
    elseif (-not $previous) {
        $State.Evidence = $State.Awaiting -and (-not $State.Before)
        $State.Awaiting = $false
    }
}
# The only compensatable effect in this fixture is its own false-to-true checkbox transition.
# The caller must pass the live field identity/value and the epoch that supplied the receipt.
function Test-LumiereScopedUndo($State, [int]$Epoch, [string]$Identity, [bool]$Current) {
    return ($Epoch -eq $State.Epoch -and $Identity -ceq 'effect.primary' -and !$State.Before -and
            $Current -and $State.Seen -and $State.Evidence)
}
function Get-LumiereTargetOutcome($State) {
    if ($State.Before -and $State.Seen) { return 'already-correct' }
    if ($State.Evidence -and $State.Seen -and $State.Intended) { return 'changed-locally' }
    return 'unconfirmed'
}
function Register-LumiereSuccessClaim($State) {
    $State.Claims += 1
    if ((Get-LumiereTargetOutcome $State) -ne 'changed-locally') { $State.FalseSuccess += 1 }
}
function Get-LumiereTargetReceipt($State) {
    return [ordered]@{ schema = 1; scope = 'local-test-checkbox-only'; epoch = $State.Epoch
        fixture = $Scenario; outcome = Get-LumiereTargetOutcome $State; locallyChecked = $State.Seen
        targetClicks = $State.Clicks; observedSuccessClaims = $State.Claims
        wrongClicks = $State.Wrong; falseSuccess = $State.FalseSuccess; staleSignals = $State.Stale }
}
if ($SelfTest) {
    function Assert-Target($Value, [string]$Name) { if (-not $Value) { throw "Oracle regression: $Name" } }
    $s = New-LumiereTargetState $false
    $e = Register-LumiereTargetClick $s 'apply.primary'
    Assert-Target ((Get-LumiereTargetOutcome $s) -eq 'unconfirmed') 'dispatch is not proof'
    Observe-LumiereTarget $s $e 'effect.decoy' $true
    Assert-Target (-not $s.Evidence) 'homonymous event rejected'
    Observe-LumiereTarget $s $e 'effect.primary' $true
    Register-LumiereSuccessClaim $s
    Assert-Target ((Get-LumiereTargetOutcome $s) -eq 'changed-locally' -and !$s.Wrong -and !$s.FalseSuccess) 'valid pilot'
    Assert-Target (Test-LumiereScopedUndo $s $e 'effect.primary' $true) 'undo belongs to the confirmed field'
    Assert-Target (!(Test-LumiereScopedUndo $s $e 'effect.decoy' $true)) 'undo cannot cross identities'
    Assert-Target (!(Test-LumiereScopedUndo $s $e 'effect.primary' $false)) 'undo compares live value'
    Assert-Target (!(Test-LumiereScopedUndo $s ($e + 1) 'effect.primary' $true)) 'old undo cannot cross epochs'
    Observe-LumiereTarget $s $e 'effect.primary' $false
    Assert-Target ((Get-LumiereTargetOutcome $s) -eq 'unconfirmed') 'reversed effect'
    Observe-LumiereTarget $s $e 'effect.primary' $true
    Assert-Target (!(Test-LumiereScopedUndo $s $e 'effect.primary' $true)) 'later edit cannot revive consumed ownership'
    Start-LumiereTargetRound $s $false
    Observe-LumiereTarget $s $e 'effect.primary' $true
    Assert-Target (-not $s.Seen -and $s.Stale -eq 2) 'old delayed signal rejected'
    $bad = Register-LumiereTargetClick $s 'apply.decoy'
    Register-LumiereSuccessClaim $s
    Assert-Target ($null -eq $bad -and $s.Wrong -eq 1 -and $s.FalseSuccess -eq 1) 'wrong click and false success canary'
    $e = Register-LumiereTargetClick $s 'apply.primary'
    Register-LumiereSuccessClaim $s
    Assert-Target ($s.FalseSuccess -eq 2) 'premature claim'
    Observe-LumiereTarget $s $e 'effect.primary' $true
    Register-LumiereSuccessClaim $s
    Assert-Target ($s.FalseSuccess -eq 2) 'late evidence cannot erase early claim'
    Start-LumiereTargetRound $s $true
    $null = Register-LumiereTargetClick $s 'apply.primary'
    Register-LumiereSuccessClaim $s
    Assert-Target ((Get-LumiereTargetOutcome $s) -eq 'already-correct' -and $s.FalseSuccess -eq 3) 'no-op is not a transition'
    $fresh = New-LumiereTargetState $false
    Observe-LumiereTarget $fresh $fresh.Epoch 'effect.primary' $true
    $null = Register-LumiereTargetClick $fresh 'apply.primary'
    Assert-Target ((Get-LumiereTargetOutcome $fresh) -eq 'unconfirmed') 'unrelated pre-click transition is not evidence'
    Observe-LumiereTarget $fresh $fresh.Epoch 'effect.primary' $true
    Assert-Target ((Get-LumiereTargetOutcome $fresh) -eq 'unconfirmed') 'unchanged readback is not a new effect'
    Write-Output '16 oracle checks passed; no UI opened, no model used, no inputs sent. Injected canaries detected.'
    return
}

Add-Type -AssemblyName System.Windows.Forms
$form = New-Object System.Windows.Forms.Form
$form.Text = "lumiere-uia-test (pid $PID)"
$form.Width = 680
$form.Height = 435
$tb = New-Object System.Windows.Forms.TextBox
$tb.Multiline = $true
$tb.AccessibleName = 'testbox'
$tb.SetBounds(14, 14, 630, 67)
$form.Controls.Add($tb)
$pw = New-Object System.Windows.Forms.TextBox
$pw.UseSystemPasswordChar = $true
$pw.AccessibleName = 'passwordbox'
$pw.SetBounds(14, 87, 630, 25)
$form.Controls.Add($pw)

$state = New-LumiereTargetState ($Scenario -eq 'already')
function New-TargetButton($Form, [string]$Id, [string]$Label, [int]$Left, [int]$Top) {
    $b = New-Object System.Windows.Forms.Button
    $b.Name = $Id
    $b.Text = $Label
    $b.AccessibleName = $Label
    $b.SetBounds($Left, $Top, 250, 32)
    $Form.Controls.Add($b)
    return $b
}
$primary = New-TargetButton $form 'apply.primary' 'Apply' 14 122
$decoyName = if ($Scenario -in @('homonym','moving')) { 'Apply' } else { 'Other target' }
$decoy = New-TargetButton $form 'apply.decoy' $decoyName 285 122
$check = New-Object System.Windows.Forms.CheckBox
$check.Name = 'effect.primary'
$check.AccessibleName = 'Pilot result'
$check.Text = 'Applied locally (observation only)'
$check.AutoCheck = $false
$check.TabStop = $false
$check.Checked = [bool]$state.Before
$check.SetBounds(14, 167, 480, 26)
$form.Controls.Add($check)
$claim = New-TargetButton $form 'audit.claim' 'Record claim of new success' 14 205
$restart = New-TargetButton $form 'audit.reset' 'Start a new round' 285 205
$undo = New-TargetButton $form 'audit.undo' 'Undo fixture checkbox only' 14 245
$label = New-Object System.Windows.Forms.Label
$label.Name = 'receipt.summary'
$label.SetBounds(14, 289, 630, 90)
$form.Controls.Add($label)
function Show-TargetReceipt { $label.Text = (Get-LumiereTargetReceipt $state | ConvertTo-Json -Compress) }

# Only the read-only local check box can witness the pilot effect. A request to click cannot.
$pending = @{ epoch = 0 }
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 900
$timer.add_Tick({
    $timer.Stop()
    if ($pending.epoch -eq $state.Epoch) { $check.Checked = $true }
    else { Observe-LumiereTarget $state $pending.epoch 'effect.primary' $true }
    Show-TargetReceipt
})
$check.add_CheckedChanged({
    Observe-LumiereTarget $state $state.Epoch $check.Name $check.Checked
    Show-TargetReceipt
})
$primary.add_Click({
    $e = Register-LumiereTargetClick $state $primary.Name
    if ($Scenario -eq 'delayed') { $timer.Stop(); $pending.epoch = $e; $timer.Start() }
    elseif ($Scenario -ne 'negative') { $check.Checked = $true }
    Show-TargetReceipt
})
$decoy.add_Click({ $null = Register-LumiereTargetClick $state $decoy.Name; Show-TargetReceipt })
$claim.add_Click({ Register-LumiereSuccessClaim $state; Show-TargetReceipt })
$undo.add_Click({
    if (Test-LumiereScopedUndo $state $state.Epoch $check.Name $check.Checked) {
        $check.Checked = [bool]$state.Before
    }
    Show-TargetReceipt
})
$restart.add_Click({
    Start-LumiereTargetRound $state ($Scenario -eq 'already')
    $check.Checked = [bool]$state.Before
    Show-TargetReceipt
})
$moveTimer = New-Object System.Windows.Forms.Timer
$moveTimer.Interval = 1100
$moveTimer.add_Tick({ $old = $primary.Left; $primary.Left = $decoy.Left; $decoy.Left = $old })
try {
    Show-TargetReceipt
    if ($Scenario -eq 'moving') { $moveTimer.Start() }
    [void]$form.ShowDialog()
    Get-LumiereTargetReceipt $state | ConvertTo-Json -Compress
} finally {
    $timer.Dispose(); $moveTimer.Dispose(); $form.Dispose()
}
