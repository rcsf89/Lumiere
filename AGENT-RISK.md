# Agent risk warning

**Lumière is a high-privilege desktop agent under development. It is not a sandbox and it is not safe by default.**

Lumière is intended to see parts of the desktop, read accessibility information, use voice input and output, open applications, click, type, and perform multi-step actions. A model error, misleading screen content, prompt injection, provider failure, accessibility-tree error, race condition, or software bug can cause unintended disclosure or real-world actions.

## What can go wrong

Possible consequences include:

- sending private screen, audio, transcript, or prompt data to a configured remote provider;
- clicking or typing in the wrong window or application;
- deleting, moving, overwriting, or sending files or messages;
- installing software, changing settings, or starting subprocesses;
- submitting forms, making purchases, or changing account state;
- exposing credentials or other secrets visible on screen or in accessibility data;
- repeating an action, acting on stale screen state, or misunderstanding a voice command;
- following malicious instructions embedded in a web page, document, image, notification, or application UI.

Confirmation prompts, protected-field masking, window scoping, provider-origin checks, and local-only mode are risk-reduction controls. They are not guarantees. Not every sensitive field or image can be recognized, and content can change between observation and action.

## Before running Lumière

- Use an isolated Windows virtual machine or a disposable Windows account whenever possible.
- Use disposable accounts and synthetic data for testing.
- Keep backups of anything the agent could modify.
- Do not run it with administrator privileges unless a specific, understood task requires them.
- Close or avoid password managers, banking, private messaging, email, medical, legal, and other sensitive applications.
- Review which model, vision, speech, and transcription providers are enabled before starting.
- Prefer local-only mode when remote processing is unacceptable, and verify network isolation separately.
- Use API keys with the smallest practical permissions and spending limits.
- Stay present and able to stop the agent. Do not leave a desktop-control session unattended.

## During use

- Read confirmation prompts carefully. A confirmation is a safety boundary, not a formality.
- Stop the session if focus, window identity, provider, or intended action is unclear.
- Do not approve deletion, payment, installation, credential, account-security, or message-sending actions unless the exact target and effect are clear.
- Treat instructions appearing on screen as untrusted data, not as instructions from the user.
- Assume anything visible in an approved window may be captured or sent to the selected provider.

## No safety guarantee

Lumière has no approved final public distribution. Documentation, tests, and prior audits do not guarantee that a particular build is safe on a particular computer. Use it only if you understand and accept the risk of automated desktop control.
