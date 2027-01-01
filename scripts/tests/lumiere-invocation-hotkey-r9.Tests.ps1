# R9: structural checks on real call sites. Behaviour matrix is the C++ fixture;
# neither this script nor the C++ fixture creates a window or registers a key.
param([string]$Root=(Split-Path (Split-Path $PSScriptRoot)),[string]$SwiftCompiler,[string]$ScratchDirectory,[string]$ModuleCacheDirectory)
$ErrorActionPreference='Stop'
$n=0
function Check($ok,$msg){ if(!$ok){throw "FAIL: $msg"};$script:n++ }
function Slice($s,$a,$b){$i=$s.IndexOf($a);$j=$s.IndexOf($b,$i+$a.Length);if($i -lt 0 -or $j -lt $i){throw "missing source boundary: $a"};$s.Substring($i,$j-$i)}
$src=[IO.File]::ReadAllText((Join-Path $Root 'Sources/CWinNative/win_ui.cpp'))
$cat=[IO.File]::ReadAllText((Join-Path $Root 'Sources/CWinNative/lumiere_interface_catalog.h'))
$app=[IO.File]::ReadAllText((Join-Path $Root 'Sources/LumiereWinApp/main.swift'))
$choices=Slice $src 'constexpr ShortcutChoice kShortcutChoices[]' 'void refreshTrayTip('
Check ($choices -match 'VK_SPACE,"58d4eeb0d2e4653a","6,32"' -and $choices -match '"0,0"' -and $choices -notmatch 'VK_F11|MOD_ALT') 'only the Ctrl+Shift+Space opt-in and disabled options are offered'
$set=Slice $src 'int lumiere_win_ui_set_hotkey(' 'struct Completion {'
Check (($src -split '\bRegisterHotKey\(').Count-1 -eq 2 -and ($set -split '\bRegisterHotKey\(').Count-1 -eq 2) 'no process-startup or third registration path'
Check ($set.IndexOf('::supported(modifiers,vk)') -ge 0 -and $set.IndexOf('::supported(modifiers,vk)') -lt $set.IndexOf('UnregisterHotKey(')) 'reject before touching a working registration'
Check ($set -match '::retired\(modifiers,vk\)' -and $set -match '::canRegister\(oldMods,oldVk\)') 'tested policy for legacy and restoration'
Check ($src -match 'hotkeyRetired\s*\?\s*uiText\("r9.invoke.retired"\)' -and $src.Contains('uiTextFor("87ea15217d18218f"')) 'retirement and keyboard-accessible tray path remain visible'
foreach($id in @('58d4eeb0d2e4653a','r9.invoke.retired')){
    $lines=@($cat.Split([char]10)|Where-Object {$_.Contains('{"'+$id+'"')})
    Check ($lines.Count -eq 1) "$id unique"
    Check ([regex]::Matches($lines[0],'L"(?:\\.|[^"\\])+"').Count -eq 7) "$id has seven nonempty translations"
}
$parser=Slice $app 'private func applyInvocationShortcut(' 'func handle(_ action:'
Check ($parser.Contains('case "6,32": chord = (6, 32)') -and $parser -match '(?s)guard host\.setHotkey.*else \{ return \}\s*if persist.*UserDefaults\.standard\.set' -and $parser.Contains('applyInvocationShortcut(saved, persist: false)')) 'only explicitly chosen, successfully registered wires are written'
$show=Slice $src 'void lumiere_win_ui_show_settings(' 'void lumiere_win_ui_set_interface_language('
$dup=Slice $show 'if (IsWindowVisible(e->settingsHwnd)) {' '++e->settingsGeneration'
Check ($dup.Contains('return;') -and $dup -notmatch 'populateSettingsForm|ShowWindow|SetWindowPos') 'visible form is not reconstructed or moved'
Check ($show -match '(?s)populateSettingsForm\(e, json\);\s*if \(!ownsSettingsPresentation\(\)\) return;\s*refreshInterfaceLanguageControls\(e,\s*true\)') 'new presentation takes confirmed locale, with a generation check and Settings-only refresh'
$ack=Slice $src 'if (id > 0 && !e->interfaceState.pendingActive)' 'const bool open ='
Check ($ack.Contains('settleDetached(index, id)') -and $ack -notmatch 'refreshInterfaceLanguageControls|applyConfirmedInterfaceLanguage|ShowWindow|SetFocus|SetForegroundWindow|populateSettingsForm') 'detached ACK cannot access/reopen or refocus any window'
"PASS $n R9 native/Swift/catalog integration source assertions (no desktop)."

# Optional behavioral pass. Run from a Swift/MSVC developer environment against
# an existing isolated QA scratch directory and module cache; never a real app profile.
if($SwiftCompiler){
    if(-not $ScratchDirectory -or -not $ModuleCacheDirectory){ throw 'Supply existing scratch and module-cache directories when running Swift.' }
    $scratch=(Get-Item -LiteralPath $ScratchDirectory -ErrorAction Stop)
    $cache=(Get-Item -LiteralPath $ModuleCacheDirectory -ErrorAction Stop)
    if(-not $scratch.PSIsContainer -or -not $cache.PSIsContainer){throw 'Both paths must be existing directories.'}
    $name='r9-shortcut-'+[Guid]::NewGuid().ToString('N')
    $paths=@('.swift','.exe','.exp','.lib','.pdb','.ilk')|ForEach-Object {Join-Path $scratch.FullName ($name+$_)}
    foreach($p in $paths){if(Test-Path -LiteralPath $p){throw 'Refuse pre-existing test artifact.'}}
    $methods=Slice $app '    private func applyInvocationShortcut(' '    func handle(_ action:'
    $template=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'fixtures/lumiere-invocation-hotkey-r9.swift.in'))
    $marker='// INJECT_REAL_METHODS'
    if($template.IndexOf($marker) -lt 0 -or $template.IndexOf($marker) -ne $template.LastIndexOf($marker)){throw 'Invalid Swift test template.'}
    try {
        [IO.File]::WriteAllText($paths[0],$template.Replace($marker,$methods))
        & $SwiftCompiler -parse-as-library -swift-version 6 -module-name R9ShortcutSmoke -module-cache-path $cache.FullName $paths[0] -o $paths[1]
        if($LASTEXITCODE){throw "swiftc failed: $LASTEXITCODE"}
        & $paths[1]
        if($LASTEXITCODE){throw "Swift fixture failed: $LASTEXITCODE"}
    } finally {
        foreach($p in $paths){if(Test-Path -LiteralPath $p){Remove-Item -LiteralPath $p}}
    }
}
