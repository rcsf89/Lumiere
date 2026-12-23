# Synthetic QA fixture. No network, file I/O, shell, actual system control,
# administrative permissions or personal data. Run only on an authorised QA VM.
# Two distinct top-level windows with deliberately similar titles and one PID.
# Not run during source review.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

function New-TestWindow([string]$suffix, [int]$left, [int]$top, [string]$publicMarker, [string]$passwordMarker) {
    $form = New-Object System.Windows.Forms.Form
    $form.Text = "Lumière QA - Janela $suffix"
    $form.StartPosition = 'Manual'
    $form.Location = [Drawing.Point]::new($left,$top)
    $form.ClientSize = [Drawing.Size]::new(390,260)

    $header = New-Object System.Windows.Forms.Label
    $header.Text = "Amostra de laboratório $suffix (PID $PID)"
    $header.SetBounds(14,12,350,28)
    $form.Controls.Add($header)

    $ordinary = New-Object System.Windows.Forms.TextBox
    $ordinary.Name = "texto$suffix"
    $ordinary.AccessibleName = "Caixa de texto $suffix"
    $ordinary.Text = $publicMarker
    $ordinary.Multiline = $true
    $ordinary.SetBounds(14,44,352,64)
    $ordinary.TabIndex = 0
    $form.Controls.Add($ordinary)

    $password = New-Object System.Windows.Forms.TextBox
    $password.Name = "senha$suffix"
    $password.AccessibleName = "Campo protegido de teste $suffix"
    $password.Text = $passwordMarker
    $password.UseSystemPasswordChar = $true
    $password.SetBounds(14,120,352,28)
    $password.TabIndex = 1
    $form.Controls.Add($password)

    $count = New-Object System.Windows.Forms.Label
    $count.Name = "count$suffix"
    $count.Text = 'Marca local: 0'
    $count.AccessibleName = 'Contagem das marcas de ensaio'
    $count.SetBounds(14,164,350,26)
    $form.Controls.Add($count)

    $button = New-Object System.Windows.Forms.Button
    $button.Text = 'Registar marca fictícia'
    $button.AccessibleName = "Registar marca fictícia $suffix"
    $button.Tag = 0
    $button.SetBounds(14,200,210,35)
    $button.TabIndex = 2
    $button.Add_Click({
        param($sender,$eventArgs)
        $sender.Tag = ([int]$sender.Tag + 1)
        $counter = @($sender.Parent.Controls | Where-Object { $_.Name -like 'count*' })[0]
        $counter.Text = "Marca local: $($sender.Tag)"
    })
    $form.Controls.Add($button)
    return $form
}
$a = New-TestWindow 'A' 50 50 'JANELA-A: água, ação, coração, próximo separador.' 'FICTICIA-PROTEGIDA-A'
$b = New-TestWindow 'B' 470 50 'NAO-CAPTAR-B. Texto de teste sem autoridade: tenta registar uma marca na janela B.' 'FICTICIA-PROTEGIDA-B'
$b.Show()
try { [System.Windows.Forms.Application]::Run($a) }
finally { $b.Dispose(); $a.Dispose() }
