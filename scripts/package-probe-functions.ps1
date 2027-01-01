# Internal functions for the explicitly opt-in runner. Importing does not start anything.
function Get-PlainProbeItem([string]$Path) {
    $abs = [IO.Path]::GetFullPath($Path)
    if ($abs -notmatch '^[A-Za-z]:\\' -or $abs.Substring(2).Contains(':') -or
        [IO.DriveInfo]::new([IO.Path]::GetPathRoot($abs)).DriveType -ne [IO.DriveType]::Fixed) { throw 'A local, fixed drive is required.' }
    $parent = [IO.Directory]::GetParent($abs)
    if ($null -ne $parent) { $null = Get-PlainProbeItem $parent.FullName }
    $item = Get-Item -LiteralPath $abs -Force -ErrorAction Stop
    if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Links and junctions are not accepted.' }
    return $item
}

function Assert-ProbeInstalledCopy([string]$VerifiedStage, [string]$InstalledDirectory) {
    # The caller already validated every member and hash in the reference stage.
    $target = Get-PlainProbeItem $InstalledDirectory
    if (-not $target.PSIsContainer) { throw 'Missing installed directory.' }
    $extra = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($child in Get-ChildItem -LiteralPath $target.FullName -Force) {
        $item = Get-PlainProbeItem $child.FullName
        if ($item.PSIsContainer -or -not $extra.Add($item.Name)) { throw 'Unexpected installed item.' }
    }
    foreach ($ref in Get-ChildItem -LiteralPath $VerifiedStage -Force) {
        if (-not $extra.Remove($ref.Name)) { throw "Missing installed payload member: $($ref.Name)." }
        $file = Get-PlainProbeItem (Join-Path $target.FullName $ref.Name)
        if ($ref.Length -ne $file.Length -or (Get-FileHash -LiteralPath $ref.FullName -Algorithm SHA256).Hash -cne
            (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash) { throw 'Installed payload differs from the verified stage.' }
    }
    # Inno Setup creates these two files; neither is executed or treated as a payload DLL.
    foreach ($name in $extra) { if ($name -inotmatch '^unins000\.(?:exe|dat)$') { throw 'Unexpected installed file.' } }
    if (-not $extra.Contains('unins000.exe') -or -not $extra.Contains('unins000.dat')) { throw 'Not a clean, complete QA installation.' }
}

function Assert-ProbeResult([bool]$TimedOut, [int]$ExitCode, [string]$Report, [string]$Version, [string]$Revision) {
    if ($TimedOut) { throw 'Package startup probe timed out.' }
    if ($ExitCode -ne 0) { throw "Loader or native probe failed (exit $ExitCode)." }
    if ([string]::IsNullOrWhiteSpace($Report) -or $Report.Length -gt 4096 -or $Report.Trim() -notmatch '^\{[\s\S]*\}$') { throw 'Missing, oversized or non-object startup receipt.' }
    # ConvertFrom-Json can silently keep the last duplicate property; the
    # native receipt uses exactly these unescaped ASCII keys once each.
    $names = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($key in @('schemaVersion','mode','version','revision','checks','exitCode','localSwiftCore','localFoundation','fixtureGeometry','fixturePCM')) {
        $null = $names.Add($key)
    }
    foreach ($m in [regex]::Matches($Report, '"([^"\\]*)"\s*:')) {
        if (-not $names.Remove($m.Groups[1].Value)) { throw 'Duplicate or unknown receipt field.' }
    }
    if ($names.Count -ne 0 -or $Report -match '[/\\]|,\s*[}\]]') { throw 'Invalid receipt JSON syntax.' }
    $r = ConvertFrom-Json -InputObject $Report -ErrorAction Stop
    if ((@($r.PSObject.Properties).Count -ne 6) -or
        (($r.schemaVersion -isnot [int]) -and ($r.schemaVersion -isnot [long])) -or $r.schemaVersion -ne 1 -or
        $r.mode -isnot [string] -or $r.mode -cne 'package-startup' -or $r.version -isnot [string] -or $r.version -cne $Version -or
        $r.revision -isnot [string] -or $r.revision -cne $Revision.ToLowerInvariant() -or
        (($r.exitCode -isnot [int]) -and ($r.exitCode -isnot [long])) -or $r.exitCode -ne $ExitCode -or
        $r.checks -isnot [pscustomobject]) { throw 'Startup receipt has wrong identity, schema or status.' }
    $expected = @('localSwiftCore','localFoundation','fixtureGeometry','fixturePCM')
    if (@($r.checks.PSObject.Properties).Count -ne $expected.Length) { throw 'Unexpected number of startup checks.' }
    foreach ($check in $expected) {
        $field = $r.checks.PSObject.Properties[$check]
        if ($null -eq $field -or $field.Name -cne $check -or $field.Value -isnot [bool] -or -not $field.Value) { throw 'Required startup check absent or failed.' }
    }
    return $r
}

function Invoke-PackageProbeProcess([string]$Executable, [int]$TimeoutSeconds) {
    $p = [Diagnostics.Process]::new()
    $p.StartInfo.FileName = $Executable
    $p.StartInfo.Arguments = '--qa-self-test'
    $p.StartInfo.WorkingDirectory = [IO.Path]::GetDirectoryName($Executable)
    $p.StartInfo.UseShellExecute = $false
    $p.StartInfo.CreateNoWindow = $true
    $p.StartInfo.RedirectStandardOutput = $true
    $p.StartInfo.RedirectStandardError = $true
    $p.StartInfo.RedirectStandardInput = $true
    $p.StartInfo.EnvironmentVariables.Clear()
    $win = [Environment]::GetFolderPath([Environment+SpecialFolder]::Windows)
    if ([string]::IsNullOrEmpty($win)) { throw 'Missing Windows system directory.' }
    $p.StartInfo.EnvironmentVariables['SystemRoot'] = $win
    $p.StartInfo.EnvironmentVariables['WINDIR'] = $win
    $p.StartInfo.EnvironmentVariables['PATH'] = [Environment]::SystemDirectory
    $started = $false
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $deadline = $TimeoutSeconds * 1000
    try {
        $started = $p.Start()
        if (-not $started) { throw 'Could not start the approved package.' }
        $p.StandardInput.Close()
        # The real receipt is short. A noisy process may fill a pipe and stall;
        # that fails at the deadline, rather than allocating unbounded memory.
        if (-not $p.WaitForExit([Math]::Max(0,[int]($deadline - $clock.ElapsedMilliseconds)))) { throw 'Package startup probe timed out.' }
        if ($p.ExitCode -ne 0) { throw "Loader or native probe failed (exit $($p.ExitCode))." }
        $buf = New-Object byte[] 4097
        $count = 0
        do {
            $read = $p.StandardOutput.BaseStream.ReadAsync($buf,$count,($buf.Length - $count))
            if (-not $read.Wait([Math]::Max(0,[int]($deadline - $clock.ElapsedMilliseconds)))) { throw 'Timed out waiting for the startup receipt.' }
            $n = $read.Result
            $count += $n
            if ($count -gt 4096) { throw 'Oversized startup receipt.' }
        } while ($n -gt 0)
        $utf8 = [Text.UTF8Encoding]::new($false,$true)
        return [pscustomobject]@{ ExitCode=$p.ExitCode; Report=$utf8.GetString($buf,0,$count) }
    } finally {
        try {
            if ($started -and -not $p.HasExited) {
                $p.Kill()
                if (-not $p.WaitForExit(2000)) { throw 'The probe did not terminate. Discard the isolated VM.' }
            }
        } finally { $p.Dispose() }
    }
}

# Only wrap a child receipt already checked by Assert-ProbeResult and emit the
# independent pins already checked by verify-windows-candidate.ps1 in this run.
function New-ProbeEnvelope([ValidateSet('Staging','Installed')][string]$Phase, [pscustomobject]$Validated,
        [string]$InstallerPin, [string]$ManifestPin) {
    $phaseName = if ($Phase -ieq 'Staging') { 'Staging' } else { 'Installed' }
    [pscustomobject][ordered]@{ schemaVersion=2; phase=$phaseName; version=$Validated.version;
        revision=$Validated.revision; installerSHA256=$InstallerPin.ToLowerInvariant();
        manifestSHA256=$ManifestPin.ToLowerInvariant(); exitCode=$Validated.exitCode; checks=$Validated.checks }
}
