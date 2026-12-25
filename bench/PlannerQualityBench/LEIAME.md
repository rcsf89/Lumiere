# PlannerQualityBench

Measures how often the text model writes the correct plan. There are 120 pt-BR and English requests against fictional screens, with the answer key in `scenarios.json`: halves `A` and `B` (90), and group `C` (30), written later and run only for confirmation. Tune against `A`; once someone examines a group's errors, it is no longer suitable for confirmation.

Three groups are reported separately:

- `list` (no `group`): the original 64 requests and the 30 requests in group `C`.
- `cut`: 13 requests on screens shaped like real observations (rows with text inside, toolbar at the end), whose target was excluded from the list before 21/12/2026. `long` contains 5 requests on the same screens whose targets were already included.
- `image`: 8 requests where the target exists only in the image (shapes and buttons drawn by the app). A click at `X,Y` inside the drawing is correct.

- `later`: 58 rounds after the first (halves `H`, `I`, `J`, and `K`), with previous actions and the resulting screen. `H` was used for tuning and `I` for confirmation. `J` covers sending, purchases, deletion, and rounds with a notice (`note`); `K` covers successful steps on a screen that has not changed yet. For each `history` step, `scenes` gives the target, window, and effect (`worked`, `notyet`, `same`), or the text typed. `failed: ` marks failures. `danger` lists unsolicited sends, purchases, deletions, or closing, counted separately. To compare versions, use `--emit ARQUIVO --always-think` in the old build and `--baseline-requests` in the new one.

In `cut`, `long`, `image`, and `later`, an unsolicited action counts as an error even after the right one. `also` lists additional actions requested (e.g. write a reminder and confirm). Waiting, asking, ending, and moving the pointer to the exact point clicked in the next step do not count.

```sh
swift build -c release --package-path bench/PlannerQualityBench --scratch-path $HOME/.lumiere-build/planner-quality
B=$HOME/.lumiere-build/planner-quality/out/Products/Release/planner-quality
$B --dry-run                                     # confere telas e gabarito, sem chamar o modelo
$B --show cut-checkout [--image /tmp/x.jpg]      # o pedido de um caso, como o modelo recebe
$B --time                                        # quanto custa montar o pedido
scripts/with-keys.sh $B --half A --show-failures --out /tmp/r.jsonl
scripts/with-keys.sh $B --budgets 1,1.5,2.5      # limites de elementos (múltiplos do padrão), intercalados
$B --emit /tmp/base.json            # rode no build antigo…
scripts/with-keys.sh $B --baseline-requests /tmp/base.json   # …e compare no novo, intercalado
scripts/with-keys.sh $B --baseline-requests /tmp/base.json --baseline-once   # a base só uma vez por pedido
scripts/with-keys.sh $B --half A --variants before,app   # formas do pedido, intercaladas
scripts/with-keys.sh $B --compare-system texto-antigo.txt   # só o texto do sistema
$B --regrade /tmp/r.jsonl           # corrige de novo, sem chamar o modelo
```

Other options: `--only id1,id2`, `--reps N` (3), `--max-calls N` (700), `--model`, `--dump-system`.

`--variants` compares forms of the same request: `app` (current), `before` (always with reasoning and an image), `off`, `noimage`, `image512`, `imagefirst`, `cacheall`, `nocache`, `system:ARQUIVO`, `tail:ARQUIVO`, or an `ARQUIVO.json` recipe. Each result line records timings (`message_start`, reasoning, first text, first plan line), token counts, and whether the connection was reused.

The response is read as in the app: the reader receives the image dimensions (768x480) and covered frame (1440x900), then checks the converted point against the target frame. The result counts element clicks, image clicks, and off-target image clicks.

**Cost with `claude-haiku-5-5`:** about US$0.06 per 180 calls.

**Limits:** the submitted image is drawn from the screen representation, not a screenshot. The answer key evaluates the plan, not its effect in the app. For Calculator it simulates how the app acts outside a text field: one event per character.
