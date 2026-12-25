# Verification in the real app (automated test mode)

Verifies a change in the packaged app on a test Mac accessed over SSH.

## Usage

1. `zsh scripts/package-app.sh` (without `--install`).
2. `sh scripts/verify-app.sh <host> "abre a Calculadora"`.
3. Inspect `before.png`, `after.png`, `result.json`, and `log.txt` in the report folder.

Options and exit codes are in the header of [`scripts/verify-app.sh`](../../../scripts/verify-app.sh). Script tests are in `scripts/tests/verify-app-test.sh`.

## Rationale

- **No port or socket.** The mode activates only with `LUMIERE_AGENT_TEST=1` plus `--agent-test-command` and `--agent-test-report`. It is a single run through the same path as “Digitar comando…”.
- **Never approves confirmation.** The test host's interface exposes only `stop()`. When confirmation is requested, the app captures the screen and exits with `awaitingConfirmation`.
- **Real gates.** Scripted decision and planning (`LUMIERE_AGENT_TEST_PROVIDER`) pass through the production router and `SafetyStepGate`, offline and at no cost.
- **End-to-end timeout** (default 60 s, maximum 600 s) covers even a stuck capture, `stop()`, or journal.
- **Report without secrets.** Actions come from the sanitized journal; speech and transcripts are not included, and all text passes through redactors. The default redactor does not mask email addresses, phone numbers, or names: do not use personal data in commands.
- **Keys (`--keys`)** come from `~/.config/lumiere/keys.env` (regular file owned by the user, mode `0600`), read-only and in memory only, with at most 3 paid calls per run.
- **One verification per machine** (host lock). The copied app lives in `~/.lumiere-build/verify/`; the installation in `~/Applications` is untouched.
- TestHost does not forward environment variables, so the script writes a `launch.sh` that uses `exec` to run the app with TestHost's permissions. With the `open` launcher, the app needs its own permissions.

## Notes

- macOS 27 may request screen-capture approval again during verification. A person responds; automation does not click.
- If the app hangs without writing the report, its raw, unredacted log stays on the host. The script discards it on return.
