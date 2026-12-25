# Lumière: isolated training and local summary

Training is **off by default**. It does not start the normal engine, move the mouse, use the keyboard, open apps/URLs or access the screen, microphone, preferences, keys or providers. It neither creates confirmations nor writes files. Reaching the end of a list is not treated as completing a task.

Once a validated build is available, the command line can be used as follows:

- `lumiere-win train`: uses only a dummy exercise included in the code; this option reads no files at all.
- `lumiere-win train --scenario text`, `--scenario navigation` or `--scenario sensitive`: step-by-step preview of three fixed scenarios without any files. Cannot be combined with `--actions-file`.
- `lumiere-win train --actions-file "C:\\QA\\acoes.txt"`: reads a UTF-8 file expressly selected by the operator, never a live model response.
- `lumiere-win run "ensaio" --dry-run`: compatibility with the old name. Task text is ignored because this mode never calls an LLM. Optionally accepts `--scenario` **or** `--actions-file` but rejects other parameters, including provider configuration, credentials, capture, `--overlay` or the real engine.

The file can contain up to 128 nonempty lines and 128 KiB. Canonical command lines are parsed, not executed. The literal marker `done` ends the list; subsequent text is invalid. The result distinguishes recognised proposals, invalid proposals and categories. It demonstrates the security taxonomy in a **dummy context**, never authorisation for an operation on a real machine. A real action still needs normal observation, scoping, confirmation and verification. The simulation neither accepts nor remembers confirmations.

Optional file reading requires an absolute path on a fixed volume; it rejects UNC paths, devices, identified remote volumes, directories, identified links/junctions and alternate streams. It checks size before reading and enforces the limit throughout the read. These checks are preflight validation, not protection against concurrent filesystem replacement. Use the first option for file-free training. The summary does not repeat the file name, path, contents or detailed error.

## Graphical demonstration

From the Lumière notification-area icon, open **Treino** and select **Texto**, **Navegação explícita** or **Ações sensíveis recusadas**. These are the CLI's three fixed scenarios, not its optional file inspection. They open in a separate read-only window. It does not accept user input, files, images or another request's content. There are no real authorisation, execution or confirmation buttons. It is not a “Concluído” capsule.

Each step shows the dummy intent and the taxonomy calculated by Core: hypothetical verdict, risk level and, for the three security refusals, protected-field, self-approval and system-permission rules. The writing scenario uses an invented editor. Navigation uses an invented application and a reserved example address without querying or opening them. The refusals are three independent assessments: a blocked real task cannot continue to subsequent steps.

This is a **synthetic preview**, not a review of an LLM plan or a real task. Training cannot transition into execution. Even a hypothetical “permitiria” does not authorise anything on Windows.

Real-session resources are now created lazily: opening training on a fresh install does not construct the real engine, catalogue, drivers, credential manager, observer or microphone. Initial setup is still explicitly available in the notification-area menu; it does not open automatically just to prepare the demo.

Before admitting a real operation, its callback reserves it. Training becomes unavailable during requests, configuration, confirmations or voice preparation, even before the capsule shows activity. Opening a voice session holds the reservation until the operator chooses **Parar agente**, and the engine must also report a training-compatible state. Training never interrupts a real request. If busy, it shows only a tray notice, never a new window that steals focus. If a new request arrives during an idle check, the delayed training result is discarded. The decimal native request identifier also prevents a response being reused between demo requests. A request contains only that identifier and one of three allowed scenario identifiers, never arbitrary text, paths or instructions. The UI closes the separate window when a real request starts.

The idle check reads only the in-memory state of an existing coordinator; it does not create one or read history. This is a conservative admission decision, not proof that an OS call started by a previous session has ended.

## Summary after a real request

`lumiere-win run "<pedido>" [opções reais] --action-summary` displays local counts in a footer; it also works with `--runtime`. This option does not turn a request into a test or change confirmations. It does not certify completion, nor write additional history to disk.

Counts contain no application/file/person names, typed text, control names, coordinates, addresses, screen data or provider messages. The journal separately maintains fixed counts since the last `clear`; counts are not sent to the model or read from journal text. Outcomes may have partial or unknown effects. In the full engine the effect count is what the executor reports; in the classic CLI, a successful return does not prove that the external effect occurred. The footer does not sanitise other normal CLI output or files the operator chooses to save during a real run.

## Pending validation

Tests were written for rejected arguments, limits, minimised content, distinguishing dummy context, loss of detailed journal entries and no inference of effects. In an isolated Windows VM, run training without a model/configuration and with networking blocked. Verify it creates no drivers/users/observation, does not touch the screen, rejects remote volumes and reparse points, and exits mixed modes before any real effect. Also validate counts with a synthetic local application request. GUI regressions are written for first opening, real-request admission, listening state, delayed responses, fixed allowed identifiers and closing without creating resources. Scenario regressions cover step lists, refusal of mixed options and Core's three absolute blocks. Still to verify in the VM: open training before initial setup and with networking blocked, request training during execution and microphone opening, and check that focus does not move, no microphone opens and no real confirmation/success state appears. Protection from concurrent filesystem changes remains out of scope.
