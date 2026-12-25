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
# Source only. Never instantiate UI Automation or inspect a live target.
$src = Get-Content -LiteralPath (Join-Path $Root 'Sources/CWinUIA/uia.cpp') -Raw
$budget = Section $src 'constexpr bool withinWalkBudget(' 'void walkChildren(WalkState& state'
Expect ($budget.Contains('!expired && maxElements>0 && maxVisited>0') -and $budget.Contains('emitted<static_cast<size_t>(maxElements) && visited<maxVisited')) 'Both visit and emitted-node limits and the deadline govern traversal.'
Expect ($budget.Contains('std::chrono::steady_clock::now()>=state.deadline') -and $budget.Contains('state.truncated=true;')) 'An exhausted budget must mark the snapshot incomplete.'
Expect ([regex]::Matches($budget,'static_assert\(').Count -eq 5) 'Compile-time fixtures cover visit limit with zero emitted nodes, deadline and node bound.'
$node = Section $src 'void walkNode(WalkState& state' 'void walkChildren(WalkState& state'
Expect ($node -match 'if \(!mayContinueWalk\(state\)\) return;\s*\+\+state.visited;\s*NodeInfo node = readNode') 'Each node is counted only after admission to the local walk budget.'
$child = Section $src 'void walkChildren(WalkState& state, IUIAutomationElement* element, int depth, int index) {' 'void restoreTreeOrder'
Expect (Before $child 'if (!mayContinueWalk(state)) return;' 'GetFirstChildElementBuildCache') 'Do not ask for a first child after budget exhaustion.'
Expect ($child -match 'while \(child\) \{\s*if \(!mayContinueWalk\(state\)\) break;\s*bool hidden') 'Recheck after an in-flight child fetch, before inspecting that child.'
Expect ($child -match 'walkNode\(state, child.get\(\), depth \+ 1, index, true\);\s*if \(!mayContinueWalk\(state\)\) break;\s*ComPtr<IUIAutomationElement> next;\s*if \(FAILED\(state.walker->GetNextSiblingElementBuildCache') 'Return from descendant walk and stop before the next sibling provider call.'
$snapshot = Section $src 'char* snapshotJson(' 'bool findByRuntimeId('
Expect ($snapshot -match 'for \(auto& page : state.pages\) \{\s*if \(!mayContinueWalk\(state\)\) break;\s*walkChildren\(state,page.element.get\(\),page.depth,page.index\);') 'Stop deferred page enumeration once its phase budget is exhausted.'
Expect ($snapshot.Contains('state.maxVisited = state.visited + allowed * 20 + 500;') -and $snapshot.Contains('if (maxInPage > 0 && !state.includeOffscreen) state.deadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(600);')) 'Keep the existing separate page quota and visible-page deadline.'
Expect ($snapshot.Contains('extra.runtimeId == state.focusedId && isInRootTree(uia, walker.get(), focused.get(), root)')) 'Keep the existing focused element identity and root ancestry check.'
Expect ($snapshot.Contains('json += state.truncated ? "true" : "false";') -and $child.Contains('state.truncated = true; // failure is not evidence that there were no children')) 'Budget exhaustion and provider failure do not make a partial tree look complete.'
Expect ($snapshot.Contains('auto turn = treeReadTurn();') -and $snapshot.Contains('if (!turn.owns_lock()) return nullptr;') -and $src.Contains('std::unique_lock<std::timed_mutex>(lock, std::chrono::milliseconds(200))')) 'Existing serialized-tree-lock admission remains fail closed.'
Expect ($src -match 'int checkedMutation\([^\r\n]+\) \{\s*if \(!check \|\| check\(context\) == 0\) return 4;\s*return SUCCEEDED\(dispatch\(\)\) \? 0 : 3;') 'The last mutation callback check is still immediately before dispatch.'
Write-Output "PASS $count UIA walk-budget source assertions; no live UI Automation call made."
