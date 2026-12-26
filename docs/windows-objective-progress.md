# Verified request progress on Windows

The floating capsule can show the progress of the current request. Use **Mostrar o progresso do pedido** in the notification-area menu to hide or show it without starting or resuming anything. It starts enabled; the preference is not written to disk.

- **A pensar · pedido pendente** and **A trabalhar · pedido em curso** reflect the current coordinator state. Once a non-wait, non-pointer-positioning action reports both success and a local effect, the title makes that explicit. It does not confirm a remote transaction or completion of the user's whole goal.
- A safety refusal, declined or expired confirmation is blocked, even after an earlier local effect. The reason remains visible in the existing detail. An interruption, error, answer, and idle are not successes. The original, brief completion pulse still requires the coordinator's terminal evidence; the Windows display additionally requires an applied, unblocked effect in the same turn.
- A new request starts fresh. Stop, session loss and generation changes invalidate previous progress. No task text or model-written plan is sent on this channel. Only a transient random turn ID and fixed evidence flags are used; they are not saved, rendered as text, sent to providers or replayed. The original confirmation card and the original answer keep priority. Hiding progress does not affect execution.

The coordinator has no independently verified list of all subgoals. There is intentionally no checklist, denominator, percentage or inferred count based on the planner's execution budget. The native accessible title uses the same fixed status, never the existing request/detail text. The progress feature adds no timer, animation or input control to the capsule.

## Validation

The portable C++ fixture in `scripts/tests/fixtures/lumiere-objective-progress.cpp` uses only synthetic IDs. Compile with a C++17 compiler without `NDEBUG` and run the fixture. The feature also requires a real Windows acceptance run: compare Narrator with the on-screen title, toggle via keyboard, refuse an action after an earlier local effect, press Stop during activity, lock/unlock, then submit a new request. Confirm no old success or pending list resurfaces and that completion never covers a confirmation or an answer.
