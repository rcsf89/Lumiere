# Undo and redo on Windows: current limits

The baseline has no Windows undo provider connected to execution. The generic journal defines strategies to restore a value or send an Undo shortcut, but no caller executes those strategies and verifies restoration. The grammar used to interpret “desfaz” or “refaz” as Ctrl+Z/Ctrl+Shift+Z. The target application owns the undo stack: the same HWND, PID and field do not prove that the next change to undo was made by Lumière. The user, the application or an autosave could have changed the stack. Confirming the command does not prove ownership either.

## Static-phase decision

- Do not offer automatic undo on Windows. An unambiguous request receives a clear refusal in European Portuguese. No history command is sent and no change is reported as undone.
- Reject recognized Undo/Redo shortcuts, including Ctrl+Z, Ctrl+Y, Ctrl+Shift+Z and Alt+Backspace, whether requested by the user, replayed or suggested by the model. Also block identified history controls in the accessibility tree, including a label inside a button, and recognized UIA Undo/Redo operations.
- The Windows journal retains minimal outcome records, but creates no undo strategies, stores no previous values as undo payloads and cannot mark an entry as reverted. Mac retains its previous policy. Training mode remains synthetic.
- An irreversible action (sending a message, making a payment or deleting data, for example) does not become reversible because it appears in a journal. There is no automatic resumption, no opening another application and no compensating action.

## Requirements for future undo support

An explicit adapter is needed for operations with a known inverse, with in-memory evidence of the original generation, process, window and element, the prior state and the expected state after the action. A new, unambiguous request must verify that the resulting state is still exactly the one observed, and obtain confirmation when the risk calls for it. Only after applying the inverse and verifying the restored state may the journal record an undo. If evidence is missing or the target has changed, refuse the undo; never assume Ctrl+Z corresponds to the assistant's last action.

Refusing shortcuts and identified controls is neither an operating-system sandbox nor an exhaustive classification of every application's semantics. Unlabelled controls, application-specific shortcuts and indirect changes may go unrecognized. The previous phase's window identity checks remain mandatory for normal actions. Synthetic tests were written for the policy, payload-free journal, refusal before dispatch and absence of artificial success; they were not run. Testing on isolated Windows remains pending.
