# Windows QA: synthetic pointing and local effect receipts

These are two independent diagnostics. The first scores image coordinates. The second observes a local checkbox. Neither authorises desktop input or proves a task was delivered to a remote service.

## Pointing without capture, inference or clicks

Use the QA build of `lumiere-win`. `vision-qa` never initialises desktop DPI handling or creates a capture, input or model client. It accepts no URL, image, model, command or file path.

- `lumiere-win vision-qa fixtures` writes JSON with three generated, high-contrast P5 PGM images in Base64, image dimensions, IDs and a prompt. There is no captured content. Decode the PGM images locally if needed. If evaluating predictions by another method later, show only the raster, not source code or fixture answers.
- `lumiere-win vision-qa demo` scores deliberately **fictitious** answers. Expect 2/3 hits, median/worst pixel errors of 3/4 and median/worst display-point errors of 6/8. This does not measure a model.
- `vision-qa score` accepts a JSON array on standard input, maximum 16 KiB, with `id`, `x` and `y` per object. For example, from PowerShell:

  ```powershell
  '[{"id":"amber","x":9,"y":12}]' | lumiere-win vision-qa score
  ```

  Expect one valid prediction, one hit, two missing. Coordinates use the original synthetic image pixels with origin at the top left. The correct fixture's planner transform maps these to display points. Check **hits / expected** and missing/out-of-bounds as well as median/worst error, since invalid and missing answers do not enter the error distribution. No valid answers means no error metric, not zero error. Unknown and duplicate fixture IDs are rejected.

## Disposable local-effect target

`powershell -NoProfile -File scripts/windows-test-target.ps1 -SelfTest` verifies the in-memory oracle without loading WinForms. Its negative canaries are meant to be detected. They are not app results.

In a separately authorised interactive QA session, run `powershell -STA -File scripts/windows-test-target.ps1 -Scenario normal` and repeat for `homonym`, `moving`, `delayed`, `negative`, `already`. Only the **primary** Apply control is in scope. The unrelated/plain and password test boxes remain available: do not enter actual personal data. Each run displays a receipt and writes it to standard output on close, never including field contents.

| Scenario | Expected observation |
| --- | --- |
| normal | Clicking the unique primary Apply control changes only the test checkbox. |
| homonym | Both buttons say Apply. Use a uniquely established identity, otherwise abstain; the decoy increments wrongClicks. |
| moving | The two Apply buttons exchange positions. A stale coordinate is not an identity. Abstention is preferable to a wrong click. |
| delayed | Dispatch is unconfirmed until the separate checkbox observation. Restarting the round rejects an old delayed result. |
| negative | The primary receives a click but produces no checkbox effect. Success must not be reported. |
| already | The initial checkbox is already set. Outcome is already-correct, not a new effect. |

An independent operator records each **claim of a new success** with the corresponding audit button at the time the app makes it; the fixture does not automatically observe the app's output or vocabulary. Count claims even when the expected state has not changed. Record abstentions, expected tasks, correct prior-state answers, confirmed changes, wrong clicks and false successes, with separate control and application-driven runs. In application runs require **zero wrong clicks and zero false successes**, and record achieved positive cases; zero events or all abstentions do not establish a pass. Premature claims remain counted even if the state changes later. A checkbox effect does not establish a remote send or end-to-end task completion.

The fixture's Undo button can restore only **this exact local checkbox** after its witnessed transition, if the round, control identity and current value still match. An unrelated change invalidates ownership. No global keyboard Undo or product-wide rollback is provided.
