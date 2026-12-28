# Source-only check: read text, never invoke the UI, provider, or any endpoint.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Join-Path $PSScriptRoot '../..'
$native = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $root 'Sources/CWinNative/win_ui.cpp')
$assembly = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $root 'Sources/LumiereWindows/WindowsSessionAssembly.swift')
$tester = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $root 'Sources/LumiereRuntime/Configuration/ProviderConnectionTester.swift')
$guide = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $root 'docs/lumiere/fornecedores-e-modelos.md')
function Expect([bool]$Condition, [string]$Reason) { if (!$Condition) { throw $Reason } }
$catalog = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $root 'Sources/CWinNative/lumiere_interface_catalog.h')
$notice = [regex]::Match($native, 'e->settingsStatusText=ok \? uiTextUtf8\("([^"]+)"\)')
Expect $notice.Success 'The native success label, not the discarded callback message, must state the limits.'
$noticeId = $notice.Groups[1].Value
$catMatch = [regex]::Match($catalog, '\{"' + [regex]::Escape($noticeId) + '",\s*\{L"([^"]+)"')
Expect $catMatch.Success 'The native success catalog entry must exist with its PT-PT default.'
$label = [regex]::Unescape($catMatch.Groups[1].Value)
Expect ($label -match 'cat\u00e1logo' -and $label -match 'n\u00e3o valida subscri\u00e7\u00e3o, quota nem custos' -and $label -match 'Testa a liga\u00e7\u00e3o') 'Listing is not a successful Go entitlement or billing check.'
Expect ($assembly.Contains($label)) 'The provider callback must communicate the same limits.'
Expect ($tester -match 'Go verificado agora, sem gera\u00e7\u00e3o\. Custo zero n\u00e3o garantido; desliga \u00abUse balance\u00bb') 'Successful Go connection checks must not imply a guarantee of inference or future cost.'
Expect ($guide -match 'Modelos Go' -and $guide -match 'does not verify the subscription, remaining quota or billing eligibility' -and $guide -match 'Testar liga\u00e7\u00e3o') 'The guide must distinguish the two controls and their evidence.'
Expect ($guide -match "does not run the selected model, verify the console's billing setting, guarantee future quota or rule out charges" -and $guide -match 'Use balance') 'The guide must state the limits of the successful connection check and advise the billing setting.'
