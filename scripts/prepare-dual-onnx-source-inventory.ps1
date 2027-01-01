# Generate an UNAPPROVED source inventory for independent review. This does not
# write a manifest, approve it, perform a build, download or run the application.
param([Parameter(Mandatory)][string]$Output)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$out=[IO.Path]::GetFullPath($Output)
if ($out.StartsWith($root.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase) -or
    [IO.Path]::GetFileName($out) -cne 'dual-onnx-source-inventory.json') { throw 'Use an external reviewed evidence directory and exact inventory filename.' }
for ($cursor=[IO.Path]::GetDirectoryName($out); $null -ne $cursor;) {
    $directory=Get-Item -LiteralPath $cursor -Force
    if (!$directory.PSIsContainer -or ($directory.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Unsafe evidence directory.' }
    $parent=[IO.Directory]::GetParent($cursor); $cursor=if($null -eq $parent){$null}else{$parent.FullName}
}
function Read-Source([string]$path) {
    $item=Get-Item -LiteralPath $path -Force
    if ($item.PSIsContainer -or $item.LinkType -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Cannot inventory a link or directory as source file.' }
    $relative=$item.FullName.Substring($root.Length+1).Replace('\','/')
    if ($relative -cnotmatch '^[A-Za-z0-9_.+@-]+(?:/[A-Za-z0-9_.+@-]+)*$' -or
        @($relative.Split('/')|Where-Object{$_ -in @('.','..') -or $_.EndsWith('.') -or $_ -match '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)'}).Count -or $item.Length -le 0) { throw 'Invalid source path/size.' }
    $stream=[IO.File]::Open($item.FullName,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
    try {
        $alg=[Security.Cryptography.SHA256]::Create()
        try { $hash=[Convert]::ToHexString($alg.ComputeHash($stream)).ToLowerInvariant() } finally { $alg.Dispose() }
        [ordered]@{ path=$relative; bytes=$stream.Length; sha256=$hash }
    } finally { $stream.Dispose() }
}
function Walk([string]$dir) {
    $item=Get-Item -LiteralPath $dir -Force
    if (!$item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Source directory may not be a junction.' }
    foreach ($child in Get-ChildItem -LiteralPath $dir -Force) {
        if ($child.PSIsContainer) { Walk $child.FullName } else { Read-Source $child.FullName }
    }
}
$files=@(foreach($leaf in @('Package.swift','README.md','LICENSE','LICENSE-MIT','LICENSING.md','NOTICE','SECURITY.md','PRIVACY.md','ASSET-PROVENANCE.md','CONTRIBUTING.md','AGENT-RISK.md','.gitattributes','.gitignore')){Read-Source (Join-Path $root $leaf)}; if(Test-Path -LiteralPath (Join-Path $root 'Package.resolved') -PathType Leaf){Read-Source (Join-Path $root 'Package.resolved')}; foreach($dir in @('Sources','Tests','Resources','scripts','docs')){Walk (Join-Path $root $dir)})
$document=[ordered]@{ schemaVersion=1; files=@($files|Sort-Object path) }
# CreateNew: never overwrite existing independently reviewed evidence.
$bytes=[Text.UTF8Encoding]::new($false).GetBytes(($document | ConvertTo-Json -Depth 10))
$stream=[IO.File]::Open($out,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
try { $stream.Write($bytes,0,$bytes.Length); $stream.Flush($true) } finally { $stream.Dispose() }
Write-Output ("Unapproved snapshot inventory: "+$files.Count+" files, bytes="+$bytes.Length)
Get-FileHash -LiteralPath $out -Algorithm SHA256