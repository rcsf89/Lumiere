# FastPath: design of the local, model-free layer

**Date:** 19/12/2026, with dated additions · **Code:** `Sources/LumiereCore/FastPath/` · **Corpus:** `docs/arquitetura/fastpath-corpus.jsonl`

FastPath corresponds to Benson's **Tier 0** (`JarvisOrchestrator.tryLocalFastPath`, `<35 ms, $0`; see `docs/pesquisa/benson.md` §2) and Freefall's **instant commands** ("scroll down", "next tab", "zoom in", "press cmd+t", "open Safari", "again" run "in about a millisecond with no model call and no key, through the same safety gate"; `docs/pesquisa/freefall.md` §2). In Lumiere it is the local path targeting **~110 ms from end of speech to action with no network calls** (`docs/pesquisa/latencia-jev.md`, "Orçamento de latência proposto"): local VAD/STT, deterministic routing rules and local execution. When FastPath cannot decide on its own, Jev is called **at most once per turn** with batched questions.

FastPath is **not** a smaller model: it classifies interim or final transcript text using rules and resolves names (apps, command aliases, AX labels). Every operation is inexpensive, predictable and testable against fixtures. The corpus alongside this document supplies the test fixture.

The routing outcomes are:

| Outcome | Meaning |
|---|---|
| `local` | Addressed to the agent; instant command recognized with **one** target. Execute immediately, without a network call. |
| `decision` | Addressed to the agent, but the local grammar cannot finish the decision (ambiguity, multiple snapshot matches, compound command, uncertain destination). Make **one** batched decision-provider call (Jev/Gemini Decision/OpenAI/OpenRouter Decisions); see `contratos.md` §5. |
| `planner` | Addressed to the agent, but the task belongs to the planner (open-ended goal, free text to compose, dependent steps, conversation). Send it to the text generator, which writes canonical lines (§3.1). |
| `ignore` | Not addressed to the agent (background conversation, TV, noise). No network, cost or response. |

Stop is the exception: it is recognized **before** every other rule, even without the wake word, and interrupts within ≤ 10 ms (§2).

## 1. Address detection: “is this for me?”

### 1.1 Wake word and transcription variants

The wake word is **"Lumiere"**, recognized at the start of an utterance or just after a turn marker (§1.3). Local STT (Apple Speech / Parakeet, `docs/pesquisa/voz.md`) transcribes proper names with predictable errors. FastPath accepts the following normalized variants **only in wake-word position** (comparisons always use normalized text; §4):

| Heard transcript | Canonical form |
|---|---|
| lumiere, lumier, lumierre, lumierre, lummiere, lumierre | Lumiere |
| "Oh Lumiere", "Ei Lumiere", "Oi Lumiere" | Lumiere (turn marker stripped in §1.3) |

Details:

- A variant counts only **at the beginning** of the utterance (first two words after removing the turn marker). "Lumiere" in the middle of an unrelated sentence ("o palácio de Lumiere é...") is **not** activation: it is `ignore`, unless the session is open (§1.2) and the rest is a command.
- Case, omitted accents and punctuation do not matter: comparison uses lowercase text without accents.
- If STT returns the wake word alone ("Lumiere."), the turn opens the session (§1.2) and waits for a command, as Siri does.

### 1.2 Open session (follow-up mode)

After an addressed turn (wake word or already-open session), the session stays **open**. Subsequent utterances are treated as addressed **until** a silence timeout (proposed default: **8 s after the preceding turn ends**, reset after every addressed utterance) or an explicit close-session command ("chega", "para", "obrigado, pode parar"; §2). Benson uses the same design ("open session" with `handleUserCommand(fromOpenSession:)`; trivial open-mic fragments ignored at $0; `benson.md` §2), as does Freefall (per-turn "is this speech for me?" decider).

Open session rules:

- During the session the wake word **need not** be repeated: "abre o Safari" → "agora fecha a aba" → "volta" are three addressed turns.
- Trivial fragments in an open session ("um", "é", "ah", "hmm", a single word without a verb) produce `ignore` at zero cost. They neither close the session nor trigger a decision.
- The session timeout is **configurable** and can be disabled (push-to-talk mode: only the wake word opens it). The default is 8 s.
- An utterance containing the wake word **reopens/rearms** the session even after expiry.

**Explicit corpus context (19/12/2026).** Because `evaluate` takes context (`sessionOpen`, `snapshot`, `lastActionLine`; §7), corpus entries whose route depends on context include an optional field:

```json
"context": {"sessionOpen": true, "snapshot": "mail-compose-pt", "lastAction": "press cmd+t"}
```

`snapshot` is a **fixture name** (§3.7), not the entire snapshot; `lastAction` is the last canonical journal line (or absent when repeating without history). An entry **without** `context` implies `sessionOpen=false`, `snapshot=nil`, `lastAction=nil`. The harness tests this convention by building `evaluate` with these defaults and overriding only declared fields. Explicit context is present for: (a) all clicks and snapshot-dependent commands (§3.5, including related `decision` entries “clica em OK” and “clica em Salva”, whose route depends on the named fixture); (b) every “de novo/repete/again” repeat and its variants (§3.6); (c) every `addressed=true` utterance **without** a wake word, for which the open session is the only evidence of address (explicit `sessionOpen=true`); (d) trivial fragments (§1.2). Repeats **without** `lastAction` were added to the corpus with the `decision` route (the local path cannot resolve a repeat without a referent; §5).

### 1.3 Background-conversation heuristics

**Only for uninvoked speech (21/12/2026).** The origin comes with the transcript (`Transcript.origin`, `RequestOrigin`). Shortcut and typed requests (`shortcut`, `typed`) are always addressed: if the grammar does not understand them they go to Decision or Planner, without asking the decision model “é comigo?”. The rules below apply to `openMicrophone`, the microphone left open after a request, which is also the default when nobody specifies the origin. Stop (§2), noise ("hum", "tá bom") and incomplete phrases ("abre o") are handled first for every origin. A partial does not count as a request. An unrecognized mid-speech clause waits for the end and is interpreted with the rest. Origin grants no permissions: the safety gate does not consult it.

FastPath decides locally whether speech is addressed only when textual evidence is strong. Otherwise it **does not** decide alone: it delegates to the decision provider (which measures `addressed_to_assistant`) or ignores the utterance, according to §5. Local evidence, in order:

1. **Wake word present** (or valid open session, §1.2) → addressed. This is the strongest evidence and the only one that does not require the rest.
2. **Instant-command verb at the start** ("abre…", "fecha…", "rola…", "clica em…", "digita…", "para") **with an open session** → addressed.
3. **Directed turn marker** at the start ("Lumiere,", "Ei, Lumiere,", "escuta,") → addressed with a wake word; without the wake word it is weak evidence.

The corpus exercises these signals for speech not addressed to the agent (background conversation, TV, third parties):

- **Third person or mention with no directed imperative:** "ele falou 'Lumiere, abre o terminal'" (quotation), "a Lumiere de hoje…" → `ignore`.
- **Conversation between people:** "você viu o que ele disse?", "depois a gente decide isso com calma" → `ignore`, even in an open session if there is no command verb or wake word and the content is conversational. An open session **does not** turn conversation into a command; it only waives the wake word when the utterance **is** a command or an answer to the agent's question.
- **Rhetorical questions or undirected remarks:** "se o assistente fosse bom, resolvia tudo sozinho, né?" → `ignore`.
- **TV/radio speech:** complete third-person sentences without an imperative directed at the agent → `ignore`.

**Rule of thumb:** when address is uncertain **without** a wake word **outside** an open session, FastPath does not guess. If the utterance resembles an agent command, use `decision` (a batched call resolves `addressed`); if it resembles background conversation, use `ignore`. In an open session, when unsure whether speech is a command or background, try the local grammar (§3): execute a unique instant-command match, otherwise use `ignore`. **Never** start a new task from ambient speech without a wake word. The decision provider correctly identified “é comigo?” with 50% of the phrase in 17/18 cases (`latencia-jev.md` §5); locally, without a wake word, a false negative is preferable. A false negative costs a repeat with the wake word; a false positive means acting on someone else's conversation.

## 2. Stop and pause (pt-BR and en)

Stop is a **pre-grammar rule**. It is tested before address, session state and every command. A match interrupts **immediately** (target: ≤ 10 ms from end of transcription to interruption; just a normalized string match), whatever the agent's state (`acting`, `thinking`, awaiting confirmation). Benson has voice `emergencyStop` plus a hardware kill switch (`Esc ×2`, `Option+Esc`, mouse movement; `benson.md` §2). Freefall has `KillSwitch::on_escape` ("Esc twice / mouse / keyboard — stop or pause"). FastPath covers voice; Esc/mouse/keyboard belong to `InputDriver`/`UserInputEvent` (`contratos.md` §6) and **do not** pass through FastPath.

Recognized forms (after turn-marker removal and §4 normalization): the form must occur as the **utterance's verb**, alone or at the start; "espera, não faz isso" also stops.

| Family | Forms (pt-BR) | Forms (en) |
|---|---|---|
| Stop everything | para, pare, para tudo, pare com isso, chega, chega de agir, cancela, cancela isso, cancela tudo, aborta, interrompe, interrompe isso | stop, stop it, halt, cancel, cancel that, abort, never mind?? — see note below |
| Pause | pausa, pausar, espera, espera aí, espera um pouco, aguenta aí, segura aí | pause, wait, hold on, hang on |
| There is no undo for a mistaken stop | — | — |

Notes:

- **"never mind"** in English is ambiguous: it may cancel a request ("esquece o que eu disse") or merely end a conversation. Treat it as **stop** when work is running and close the session when none is running; never start a new command.
- **"espera"** alone stops and pauses. With "espera, abre o Safari" (pause + new command), stop previous work and **ignore** the rest of the utterance for this turn. If the user still wants the new command, they can repeat it. Stopping is atomic: do not execute half of a stop utterance.
- Does stopping **close the session** (§1.2)? Not by default: stopping work is not dismissing the agent. "para" interrupts the action and keeps the session open (the user can say "continua" or repeat); "chega" / "pode parar" / "stop" while idle closes it. A stop match emits `AgentEvent.interrupted(.voice)` (`contratos.md` §4) and the loop decides what happens to the session.
- **False positives to avoid** (included in the corpus): "para onde fica o café?" (“para” as a preposition), "espera ele responder" (asking someone else to wait for a reply), and a quotation ("ele disse 'para!'"). None is a stop. The rule requires a verb at the beginning of the utterance or after a turn marker, ideally while the agent is working. If idle, "para" can close a session only if one is already open.

**Stop convention in the corpus** (19/12/2026): stops use `"route": "local"` and `"expected": []`, no longer `"ignore"`/`null`. Stopping is a **local** decision (no model or network) and `stop=true` already carries the full interruption semantics. The empty list only means there is no **canonical line** to execute; the effect is the interruption via `AgentEvent.interrupted(.voice)` (`contratos.md` §4), emitted by the loop from the `stop` signal. The test invariant is simple: `route == "local"` ⇔ decided locally, and `expected == actions.map(\.line)` is empty for stops or one line for commands. Closing the session on stop follows the rule above; it is a loop decision, not a routing decision.

## 3. Instant-command grammar → canonical lines (§3.1)

Each recognized command emits **one** canonical line from `docs/arquitetura/contratos.md` §3.1 (`Action.line`, tested for round-trip conversion). FastPath emits only lines that `Action` can parse: `click`, `type`, `press`, `scroll`, `open`, `open-url`, `wait` and, by direct extension of the §3.1 rules, `click @e12`, `click 640,380 right x2`, `type "…" @e7`, `press cmd+t`, `scroll @e3 0,-400`, `open "Safari"`, `open-url https://…`, `wait 300`. Nothing else. Commands requiring a line that §3.1 does not define (e.g. "arrasta da lixeira para a área de trabalho") go to `planner`; FastPath never invents them.

Grammar principle: **one instant command = one local verb + one named target (app, site, key combination, AX label) or no target**. Two action verbs ("abre o Safari e digita…") make a compound command → `decision`/`planner` (§5), not this path.

### 3.1 Open an app

```
abra o Safari            → open "Safari"
abre o chrome            → open "Google Chrome"        (alias, §4)
abre as configurações    → open "System Settings"      (pt-BR alias for System Settings)
abre o zap               → open "WhatsApp"
open Spotify             → open "Spotify"
```

- Resolve the object using the alias table (§4). With no known alias, use the spoken name verbatim (`open "nome falado"`) **only** if a matching installed app exists. `ApplicationController.open` (`contratos.md` §6) checks installed apps. If none matches, FastPath **does not** guess: use `decision`.
- Without a wake word or session, "abre o Safari" said to someone else is background conversation; §1.3 applies before the grammar.

### 3.2 Open a site or URL

```
abre o google.com        → open-url https://google.com
vai para github.com      → open-url https://github.com
open https://exemplo.com/news → open-url https://exemplo.com/news
```

- Add `https://` to a spoken domain with no scheme. Preserve a URL that already contains a scheme.
- "o site da/do/de X", "a página da/do X", "the X website", "X's site": resolve the site name from the list of sites and history, never the app of the same name. With no known address ("abre o site do banco"), use `planner` with the screen, never item selection; FastPath does not invent a URL.

### 3.3 Page navigation (scroll, tabs, back, zoom)

Window actions apply to the foreground app. Scrolling emits `scroll` with a delta in points (§3.1: `scroll @e3 0,-400` on the focused target; without an explicit target, use `.focused`):

| Utterance | Canonical line |
|---|---|
| rola para baixo / desce a página / scroll down | `scroll @focused 0,-400` |
| rola para cima / sobe a página / scroll up | `scroll @focused 0,400` |
| página abaixo / próximo | `press pagedown` |
| página acima / anterior | `press pageup` |
| nova aba / abre uma aba nova / new tab | `press cmd+t` |
| fecha a aba / fecha esta aba / close tab | `press cmd+w` |
| voltar / volta / go back | `press cmd+[` |
| zoom mais / aumenta o zoom / zoom in | `press cmd+plus` |
| zoom menos / diminui o zoom / zoom out | `press cmd+-` |
| recarrega a página / reload | `press cmd+r` |

(Key names follow the §3 vocabulary for `KeyCombo`: `"return"`, `"escape"`, `"pageup"`, `"pagedown"`, `"plus"`, etc.; the definitive list is in the enum.)

Commands with a spoken target (never routed to on-screen item selection):

| Utterance | Result |
|---|---|
| fecha a janela / fecha essa aba / close the window | `press cmd+w` |
| fecha X / sai do X / encerra o X / quit X / close X, where X is installed and running | `open "X"` and `press cmd+q` |
| Same when X is installed but not running | Message: "O app X não está aberto."; nothing opens |
| volta para o X / vai pro X / muda para o X / troca para o X / switch to X / go back to X | `open "X"`; with "e faz Y", use the same handling as "abre X e faz Y" |
| vai para o topo, o começo, o início / go to the top | `press cmd+up` |
| vai para o fim, o final da página / desce até o fim / go to the bottom | `press cmd+down` |
| abre a pasta Downloads / Documentos / Mesa / Aplicativos / open the X folder | Open Finder and use the Go menu shortcut (`⌥⌘L`, `⇧⌘O`, `⇧⌘D`, `⇧⌘A`); Imagens and other folders → `planner` |

- In Finder (or with an unknown foreground app), top and bottom use `press home` and `press end`: Cmd+↓ would open the selected item there.
- "fecha o aviso / a mensagem / o menu / isso" still refers to what is on screen (`decision`).
- With "fecha"/"close", only a catalog-resolved name closes an app. A phonetic name is accepted only with "sai", "encerra" and "quit" (and for switching back), and only for a running app.

### 3.4 Pressing keys and typing

```
pressiona cmd+t          → press cmd+t
aperta escape            → press escape
digita "voos para Lisboa" → type "voos para Lisboa"
escreve olá mundo        → type "olá mundo"
```

- Spoken combinations ("cmd t", "command shift p") follow the key grammar: known modifiers (`cmd/command/comando`, `shift`, `option/alt`, `control/ctrl`, `fn/function`) + one key. With no modifier and no known key, use `decision`.
- `digita/escreve "…"` preserves the **literal** text between quotes or the rest of the sentence in the `type "…"` line. Internal quotes are escaped in canonical format (`\"`) as in the §3.1 round trip. Without a destination (`@e7`), text goes to the focused element: §3's `typeText(text, into:)` accepts `into: nil`. Typing **in a named field** ("digita x no campo de busca") requires targeting → `decision`. The provider chooses the element; FastPath does not aim.

### 3.5 Clicking a label in the current AX snapshot

```
clica em Enviar          → click @e12      (one exact or normalized match in the snapshot)
clica no botão Salvar    → click @e7
click on Send            → click @e12
```

- Matching is **textual and local**: normalize the spoken label (§4) and compare it with `title`/`label`/`placeholder` on every `ScreenElement` in the current `AccessibilitySnapshot` (`contratos.md` §3). Count only **clickable** elements (`AXPress` in their actions and `isEnabled`).
- **Exactly one** match → `click @eN`. **Zero** → `decision` (the provider chooses by meaning, §5). **Two or more** (e.g. two “OK” buttons, one in an alert and one behind it) → `decision`. FastPath never breaks a tie by snapshot order.
- A normalized match means equality after §4 (lowercase, accents stripped, whitespace collapsed, article removed). A partial/fuzzy match ("clica no enviar" for "Send") is **not** local: use `decision`.
- With or without "em": "clica em Voltar" and "clica Voltar" follow the same rule. Clicking "no botão de fechar da janela" describes the target rather than naming its label → `decision`.

### 3.6 Undo and repeat

| Utterance | Canonical line |
|---|---|
| desfaz / desfazer / undo | `press cmd+z` |
| de novo / repete / outra vez / again | Repeat the **last** executed line from the preceding turn (see below) |

- "desfaz" always maps to the foreground app's shortcut (`cmd+z`). It is local, offline and reversible as defined by the app. If the app has no undo, the shortcut is harmless (§3.1 has no dedicated "undo" line; `press cmd+z` is the correct translation).
- "de novo" **reissues the last canonical action in the journal** (`ActionJournal`, contracts §2). Without a previous action in this session it has no referent → `decision` (or `ignore` if conversational: "ele fez de novo" is third person, §1.3).
- "refaz" (redo) → `press cmd+shift+z`, following the undo rule.
- **Context transitions:** `lastAction` reaches `evaluate` as the **last journal line** (§7, `lastActionLine`); in the corpus it appears in `context.lastAction`. Repeats can be chained: “de novo” after “de novo” reissues the same line again. The journal stores the **reissued line**, not the utterance, so repeating N times repeats the action N times. This is intentional and tested.

### 3.7 Snapshot fixtures referenced by the corpus

The `context.snapshot` field on corpus entries (§1.2) names the snapshot the test harness must construct in memory. Fixtures live in `Tests/LumiereCoreTests/FastPath/` next to the corpus, which remains the fixture for the cases; snapshots are named supporting data. In `ScreenElement` (`contratos.md` §3), `id` is the `ElementID` serialized as `e12`, etc.; `role`/`actions` follow the AX role type (`button`, `textField`, `staticText`…). Only elements with `AXPress` in their actions and `isEnabled=true` are clickable (§3.5). Unlisted elements do not exist for purposes of the fixture.

| Fixture | Locale / app | Elements |
|---|---|---|
| `mail-compose-pt` | pt-BR, Mail | `e2` button "Fechar" · `e3` button "Cancelar" · `e5` button "Voltar" · `e7` button "Salvar" · `e12` button "Enviar" |
| `mail-compose-en` | en, Mail | `e7` button "Save" · `e12` button "Send" |
| `alert-ok-duplicate` | Any locale, system alert | `e4` button "OK" · `e9` button "OK" (intentional duplicate: "clica em OK" ⇒ `decision`, §3.5) |
| `browser-search-pt` | pt-BR, browser | `e6` textField "Buscar" (placeholder "campo de busca") |
| `notes-editor` | pt-BR, Notes | `e8` textField "Notas" (placeholder "campo de notas") |

Local click mapping in the corpus: in the Portuguese fixtures, `Enviar=e12`, `Salvar=e7`, `Cancelar=e3`, `Voltar=e5`, `Fechar=e2`; in the English fixtures, `Send=e12`, `Save=e7`. The same `expected` (`click @e12`, `click @e7`, `click @e3`, `click @e5`, `click @e2`) applies in both languages because the fixtures share IDs by design. Each name becomes a synthetic `AccessibilitySnapshot` built in the test (`Tests/Fixtures/FastPath/<nome>.json` or equivalent Swift function; the corpus stays unchanged).

## 4. Normalization

FastPath makes every comparison against the utterance's **normalized form**. Normalization is local, deterministic and offline. Preserve the original text for `type` (§3.4) and logging.

1. **Case and punctuation:** lowercase; strip trailing punctuation; replace internal commas with spaces.
2. **Accents:** strip all diacritics after NFD normalization: "configurações" → `configuracoes`, "três" → `tres`. Applies to commands, AX labels and aliases.
3. **Whitespace:** collapse runs; remove a leading article from the object ("o chrome", "a aba", "o terminal" → `chrome`, `aba`, `terminal`).
4. **Spelled-out numbers** (pt-BR and en): um→1 … vinte→20, trinta→30 … cem→100; compound hundreds/thousands. Canonical form: digits. "abre 3 abas" → `3` abas (quantity >1 makes a compound command → `decision`, §5; FastPath does not open N tabs, whereas singular "nova aba" is local). Typical STT errors in numbers ("três" heard as "treis") are variants in the same table.
5. **Application aliases** (extensible, normalized table):

| Utterance | Canonical app (`open "…"`) |
|---|---|
| o chrome | Google Chrome |
| o safari | Safari |
| configurações, ajustes, ajustes do sistema, preferências do sistema | System Settings |
| o zap, whatsapp (normalized: `whatsapp`) | WhatsApp |
| o terminal | Terminal |
| o word | Microsoft Word |
| o excel | Microsoft Excel |
| o xcode | Xcode |
| o finder | Finder |
| o mail, o correio | Mail |
| o spotify | Spotify |

6. **Wake word:** apply the §1.1 variants **before** removing accents from the full utterance. Comparison is by whole word, not substring: "lumiere" inside "alumiere" does not activate.

Normalization **does not** translate (pt↔en). An English command using English grammar is recognized by the English rules (§3). Mixed commands ("open o Safari") match on either locale's verb and the normalized object. No stemming or lemmatization: "abrindo" is not "abre" (“abrindo o Safari” without the imperative goes to `decision`, not `open`).

## 5. Escalation rules

FastPath decides locally only when **certain**. Everything else escalates exactly once to the proper destination. Per-turn evaluation order:

```
1. Stop? (§2)                       → interrupt (≤10 ms), no canonical action
2. Addressed? (§1)                  → no: ignore (or decision for a plausible command without a wake word, §1.3)
3. Does the grammar match 1 unique command? (§3)
   ├─ yes, unique target            → local (+ canonical line)
   ├─ yes, but ambiguous target     → decision
   └─ no match                      → 4
4. Conversation/open question?      → planner (if addressed) / ignore (otherwise)
5. Other (task with context)        → planner if the destination is clear; decision if only the target is missing
```

| Situation | Destination | Why |
|---|---|---|
| Ambiguous target (two “OK” buttons, three tabs named X) | `decision` | One batched call chooses by meaning; FastPath does not break ties. |
| Repeat without a referent ("de novo" with `lastAction=nil`) | `decision` | No line to reissue; the provider decides whether an intent can be repeated or should be ignored. (§3.6; corpus entries without `lastAction`.) |
| `clica em "…"` without an exact/normalized match | `decision` | Semantic targeting belongs to the provider (choice/box), not string matching. |
| Partial/fuzzy label ("clica no enviar" for "Send") | `decision` | Same as above. |
| Compound command ("abre o Safari e digita…", "abre 3 abas e fecha a primeira") | `decision` if only the target/start is missing; `planner` for dependent steps | FastPath emits **one** line; a compound command needs several. |
| App cannot be resolved locally (not installed) | `decision` | The provider/planner resolves the name; FastPath does not invent one. |
| Website requested as a site, no known address ("abre o site do banco") | `planner` | The planner resolves the address from the screen; FastPath does not invent one. |
| Open-ended goal ("organiza minha caixa de entrada", "resume esta matéria") | `planner` | This needs generation/planning, not an instant command. |
| Question/conversation directed at the agent ("conta uma piada") | `planner` | The generator handles natural-language responses and can answer without acting. |
| Speech clearly directed to a third party, TV, quotation | `ignore` | §1.3. No network. |
| Trivial in-session fragment ("um", "é", "hmm") | `ignore` | Zero cost; the session remains open (§1.2). |
| Typing long free text / composing a message | `planner` | Local `type "…"` only handles short, literal dictation (§3.4). |

**Arithmetic, time and date** do not go to the model. The grammar still routes these phrases to `planner`, but the router answers before calling any model: `SpokenArithmetic` (arithmetic) and `SpokenClock` (time/date here or in a city or country). The whole request must be the question. Cities come from system time zones (`VVV`, in the request's language and English); countries come from `zone.tab`, and only if all their time zones show the same time. Unknown places, names that could refer to two different times, or countries with multiple times go to the model.

**One decision call, never two in the same turn:** when FastPath escalates to `decision`, the loop assembles **one** batch (triage + injection + target choice, same subject, `contratos.md` §5). The latency measurement was 178 ms batched vs ~900 ms sequential at the same accuracy. If the decision still cannot resolve the target, the turn goes to the planner with the context already resolved.

## 6. Using interim transcripts (speculative decisions)

STT emits interim transcripts continuously (`Transcript.isFinal == false`, `contratos.md` §3); the voice pipeline's VAD/timer, not FastPath, detects end of turn. Use of partials follows from the speculative decision experiment (`latencia-jev.md` §5: with 50% of the utterance, the provider correctly answers “é comigo?” in 17/18 cases; the route stabilizes only around 75%):

1. **Wake word in a partial:** as soon as the normalized partial starts with the wake word or a §1.1 variant, mark the turn as addressed and **open the session immediately**. Do not wait for the full phrase. This warms the pipeline (session open, follow-up timer armed) and lowers perceived end-of-turn latency.
2. **Stop in a partial:** a partial matching the stop grammar (§2) interrupts **immediately** without waiting for `isFinal`. This is the most important case: the user says "para!" mid-phrase to stop an incorrect action. Target: ≤ 10 ms from partial to interruption.
3. **Complete command in a partial:** if the partial **fully** matches an instant command (§3) **and** there is a short acoustic pause (the VAD's end-of-turn signal), FastPath may execute before the formal `isFinal`. This is Freefall's “scroll down” at 23 ms p50 (`freefall.md` §4). If the utterance could still grow ("abre o…" without an object), do **not** execute: wait for the final.
4. **Never** decide the fine-grained route (`decision`/`planner`) from a partial: destination classification uses only final text or a partial stabilized by a pause under rule 3. Interim “é comigo?” triage is only for warming up or discarding early, never for acting.

Known risk: STT revises partials as words change. Rules 1–2 are **monotonic and reversible** (opening the session and interrupting are safe), but rule 3 requires a **complete** grammar match on the current partial. If the final differs from what was executed, that is an STT error, not a FastPath error; "desfaz" (§3.6) is the remedy.

## 7. Types and functions (`Sources/LumiereCore/FastPath/`)

Main public module API (built on `Transcript`, `AccessibilitySnapshot` and `Action` from `contratos.md`):

```swift
// FastPath/FastPathDecision.swift
public enum FastPathRoute: String, Sendable, Hashable, Codable, CaseIterable {
    case local, decision, planner, ignore
}

public struct FastPathDecision: Sendable, Hashable {
    public var addressed: Bool
    public var stop: Bool
    public var route: FastPathRoute
    public var actions: [Action]                  // parsed lines (§3); only the first step of a compound request
    public var reason: FastPathReason?            // diagnostic for logs and tests (e.g. .multipleMatches, .noMatch)
    public var clarification: FastPathClarification?  // ask a question instead of acting
    public var remainder: String?                 // remainder of a compound request, for the planner
    public var directWriteTitle: String?          // spoken title of a new item
    public var actionItemKinds: [NewItemKind?]    // requested item type, parallel to `actions`
    public var intent: ScreenIntent?              // screen command resolved by the caller (media, volume, scrolling)
}

public struct FastPathConfig: Sendable, Hashable, Codable {
    public var followUpTimeout: Duration      // default 8 s (§1.2)
    public var wakeWordVariants: [String]     // §1.1
    public var appAliases: [String: String]   // §4
    public var stopPhrases: [String]          // §2
}

// FastPath/FastPathEngine.swift
public struct FastPathEngine: Sendable {
    public init(config: FastPathConfig = .default, appResolver: (any FastPathApplicationResolving)? = nil)
    /// Pure, synchronous, no I/O. Called for partials and finals alike (§6).
    public func evaluate(
        transcript: Transcript,
        sessionOpen: Bool,
        snapshot: AccessibilitySnapshot?,
        lastActionLine: String?
    ) -> FastPathDecision
    /// Same, but may wait a moment for the browser history right after launch.
    public func evaluateKnowingSites(
        transcript: Transcript,
        sessionOpen: Bool,
        snapshot: AccessibilitySnapshot?,
        lastActionLine: String?
    ) async -> FastPathDecision
    public func noteTurnEnded(addressed: Bool, at date: Date)  // currently stores nothing
}

// FastPath/Normalizer.swift
public enum TextNormalizer: Sendable {
    public static func normalize(_ text: String) -> String        // §4 (case, accents, whitespace)
    public static func normalizeNumberWords(_ text: String) -> String
    public static func stripLeadingArticle(_ normalized: String) -> String
    public static func words(_ normalized: String) -> [String]
}

// FastPath/CommandGrammar.swift
public struct CommandGrammar: Sendable {
    /// One instant command: canonical lines, a screen intent, a question, or why it did not close (§3, §5).
    public func parse(
        normalized: String,
        originalRemainder: String?,
        snapshot: AccessibilitySnapshot?,
        lastActionLine: String?
    ) -> CommandMatch
}
```

Main files (all portable, `Foundation` only):

| File | Contents |
|---|---|
| `FastPathDecision.swift` | `FastPathRoute`, `FastPathDecision`, `FastPathReason`, `FastPathClarification`, `FastPathConfig` |
| `FastPathEngine.swift` | Orchestrates §1–§2 and §5–§6 rules; open session |
| `Normalizer.swift` | §4 (accents, spelled-out numbers) |
| `CommandGrammar.swift`, `AppCommands.swift`, `TabCommands.swift`, `MediaCommands.swift`, `SearchSites.swift`, `WebAddress.swift` | §3 (apps, tabs, media and volume, sites and searches, keys, typing, clicking, undo/repeat) |
| `CompoundRequest.swift`, `NewItemRequest.swift`, `WriteIntoNewItem.swift` | Multistep requests |
| `LiveSpeech.swift` | Clause-by-clause execution while the user is speaking |
| `StopPhrases.swift` | §2 (pt-BR/en lists and verb position) |
| `Addressing.swift`, `CalledByName.swift`, `OpenMicrophoneFilter.swift` | §1 (wake word and variants, background conversation, listening for a name) |

Tests: `Tests/LumiereCoreTests/FastPath/` uses `fastpath-corpus.jsonl` (this document's corpus) as its fixture. Each entry is one case: check `addressed`, `stop` and `route`, and compare `expected` with `actions.map(\.line)` **even for stops**: `route=local`, `expected=[]`, `stop=true` (stops are local decisions with no canonical line, §2). The harness builds each entry's context from `context` (`sessionOpen`, `snapshot` → §3.7 fixture, `lastAction`). Entries without `context` use the defaults (`false`, `nil`, `nil`). No network or real snapshot.

## References

- `docs/arquitetura/contratos.md` §3.1 (canonical lines), §5 (DecisionProvider, one call per turn), §3 (`Transcript`, `AccessibilitySnapshot`, `Action`, `AgentEvent`)
- `docs/pesquisa/benson.md` §2 (zero-LLM Tier 0, open session, `emergencyStop`), §6 (voice stack)
- `docs/pesquisa/freefall.md` §2 (instant commands ~1 ms, kill switch), §4 (timings: instant command 23 ms p50)
- `docs/pesquisa/voz.md` §4 (two-stage VAD, end of turn, barge-in with muted mic + physical stop)
- `docs/pesquisa/latencia-jev.md` §5 (speculation: 50% for “é comigo?”, 75% for route) and "Orçamento de latência proposto" (local path ~110 ms; Jev one batched call)
- Corpus: `docs/arquitetura/fastpath-corpus.jsonl` (200+ pt-BR/en cases, positive and negative)
