param([string]$Root = (Split-Path (Split-Path $PSScriptRoot)))
$ErrorActionPreference = 'Stop'
$count = 0
function Check([bool]$ok, [string]$rule) {
    if (!$ok) { throw "FAIL: $rule" }
    $script:count++
}
function Section([string]$s, [string]$a, [string]$b) {
    $from=$s.IndexOf($a,[StringComparison]::Ordinal)
    if ($from -lt 0) { throw "Missing $a" }
    $to=$s.IndexOf($b,$from+$a.Length,[StringComparison]::Ordinal)
    if ($to -lt 0) { throw "Missing $b" }
    $s.Substring($from,$to-$from)
}
$src=[IO.File]::ReadAllText((Join-Path $Root 'Sources/CWinNative/win_ui.cpp'))
$overlay=[IO.File]::ReadAllText((Join-Path $Root 'Sources/LumiereWindows/WindowsOverlay.swift'))
$shell=[IO.File]::ReadAllText((Join-Path $Root 'Sources/LumiereWinApp/main.swift'))
$top=Section $src 'e->settingsHwnd = CreateWindowExW(' 'if (!e->settingsHwnd) return;'
Check (!$top.Contains('WS_VISIBLE')) 'Settings must be constructed hidden, not painted before its controls exist.'
$popup=Section $src 'void dismissProviderPopup(' 'void applyProviderSelection('
Check ($popup -match '(?s)HWND anchor = e->selectAnchor;.*closeSelectPopup\(e\);.*GetForegroundWindow\(\) == e->settingsHwnd.*IsChild\(e->settingsHwnd, anchor\).*IsWindowVisible\(anchor\).*IsWindowEnabled\(anchor\).*SetFocus\(anchor\)') 'Dismissal may return Tab navigation only to its still-visible anchor in the foreground Settings window.'
Check (([regex]::Matches($src,'dismissProviderPopup\(e\);')).Count -eq 3) 'Pointer choice, Enter and Escape share the guarded focus return.'
Check ($src -match 'if \(e && LOWORD\(wParam\) == WA_INACTIVE\) \{\s*closeSelectPopup\(e\);\s*\}') 'Switching applications closes the popup without restoring focus.'
Check ($src -match '(?s)if \(id == ID_SET_CLOSE \|\| id == IDCANCEL\) \{\s*invalidateInterfacePending\(e\);[^\r\n]*\s*cancelSettingsPresentation\(e\);[^\r\n]*\s*invalidateGoModels\(e\);\s*closeSelectPopup\(e\);\s*ShowWindow\(hwnd, SW_HIDE\);\s*return 0;') 'Keyboard cancel hides the same window and never activates an old application.'
Check ($src -match 'if \(msg == WM_CLOSE && e\) \{\s*(?:invalidateInterfacePending\(e\);[^\r\n]*\s*)?cancelSettingsPresentation\(e\);') 'The title-bar close invalidates an outstanding form request.'
Check ($src -match 'IsChild\(e->settingsHwnd, msg.hwnd\)\)\s*&& IsDialogMessageW\(e->settingsHwnd, &msg\)') 'Dialog-key dispatch stays scoped to Settings and its children.'
$menu=Section $src 'const auto menuGeneration = e->settingsPresentation.generation();' 'case ID_TRAY_TRAINING_TEXT: requestTrainingPreview'
Check ($menu -match '(?s)if \(!e->sessionAvailable \|\| menuGeneration != e->settingsPresentation.generation\(\) \|\|\s*!fg \|\| \(fg != owner && fg != menuOrigin\)\) break;.*GetWindowThreadProcessId\(origin, &pid\).*e->settingsPresentation.issue\(e->sessionAvailable && tid && pid\).*std::to_string\(request\).*ticket.c_str\(\)') 'The tray must preserve the identity of the initiating foreground and issue a new ticket.'
Check ($overlay.Contains('guard let requestID = UInt64(text), requestID != 0') -and $shell.Contains('onboarding: onboarding, requestID: requestID)')) 'The shell round-trips the ticket through asynchronous form assembly.'
$show=Section $src 'void lumiere_win_ui_show_settings(' 'void lumiere_win_ui_settings_set_go_models('
Check ($show -match '(?s)if \(!e->settingsPresentation.take\(request_id, e->sessionAvailable\)\) return;.*e->settingsRequestOrigin = nullptr;.*if \(!origin \|\| !originThread\) return;') 'A stale reply must not consume the newest foreground request; each matching request is one-shot.'
Check ($show -match '(?s)fg == origin.*GetWindowThreadProcessId\(fg, &pid\) == originThread && pid == originProcess.*e->settingsPresentation.owns\(request_id, e->sessionAvailable\).*!e->reviewHwnd && !e->queuedConfirmations.load\(\) && e->pillState != 4') 'Check foreground identity and confirmation state before presentation.'
Check ($show -match '(?s)if \(!ownsSettingsPresentation\(\)\) return;.*populateSettingsForm\(e, json\);.*if \(!ownsSettingsPresentation\(\)\) return;\s*SetWindowPos.*SWP_NOZORDER \| SWP_NOACTIVATE\);\s*if \(!ownsSettingsPresentation\(\)\) return;\s*ShowWindow\(e->settingsHwnd, SW_SHOWNOACTIVATE\);') 'Prepare before showing and recheck foreground before changing window placement.'
Check ($show -match 'if \(ownsSettingsPresentation\(\) && IsWindowVisible\(e->settingsHwnd\) && !IsIconic\(e->settingsHwnd\)\)\s*SetForegroundWindow\(e->settingsHwnd\);' -and !$show.Contains('SetForegroundWindow(origin)')) 'Never explicitly activate the previous foreground app.'
$cancel=Section $src 'void cancelSettingsPresentation(' 'LRESULT CALLBACK settingsProc('
Check ($cancel.Contains('e->settingsPresentation.cancel();') -and $cancel.Contains('e->settingsRequestOrigin = nullptr;')) 'Close and native revocation retire both pending and already consumed requests.'
$session=Section $src 'void setSessionAvailable(UiEngine* e, bool available) {' 'bool sessionKnownUnlocked('
Check ($session -match '(?s)e->sessionAvailable = available;\s*if \(!available\)\s*\{\s*e->guideOrigin = \{\};\s*cancelSettingsPresentation\(e\);\s*\}.*if \(changed\) fireAction\(e, 16,') 'Session loss revokes the native request before notifying Swift; unlock does not reissue it.'
Check ($show -match '(?s)createSettingsWindow\(e\);\s*\}\s*if \(!ownsSettingsPresentation\(\)\) return;.*populateSettingsForm' -and ([regex]::Matches($show,'if \(!ownsSettingsPresentation\(\)\) return;')).Count -ge 5) 'Revalidate the same generation across reentrant window operations.'
Check (([regex]::Matches($show,'ShowWindow\(e->settingsHwnd, SW_SHOWNOACTIVATE\);')).Count -eq 2 -and !($show -match 'ShowWindow\(e->settingsHwnd,\s*(SW_RESTORE|SW_SHOW)\)')) 'Both ShowWindow attempts are non-activating; only the final fenced call can activate.'
Write-Output "PASS $count Settings focus source assertions; not a desktop test."
