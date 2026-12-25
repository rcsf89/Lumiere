# Security policy

Lumière can observe a desktop, use accessibility information, inject input, open applications, and communicate with user-selected model or voice providers. Security defects can therefore expose private information or cause real actions on a user's computer. Please handle reports carefully.

Read [AGENT-RISK.md](AGENT-RISK.md) and [PRIVACY.md](PRIVACY.md) before testing or reporting.

## Reporting a vulnerability

No dedicated security contact or guaranteed response time is published at this time.

- If GitHub private vulnerability reporting is available for this repository, use it.
- If it is not available, open a minimal public issue asking the maintainer for a private reporting channel. Do not include exploit details, secrets, personal data, private screenshots, recordings, or logs in that issue.
- Never post API keys, tokens, passwords, session data, or another person's private information in an issue or pull request.

A useful private report includes the affected version or commit, Windows version, configuration relevant to the issue, minimal reproduction steps using disposable data, expected and actual behavior, and the security impact. Redact secrets and personal information before sending logs or images.

## Testing boundaries

- Test only on systems and accounts you own or are explicitly authorized to test.
- Prefer an isolated Windows virtual machine, disposable accounts, and synthetic data.
- Do not test against third-party services, other people's computers, or production accounts.
- Stop if testing would delete data, make a payment, install software, change account security, send messages, or expose credentials.
- Do not use a real API key when a fake or tightly limited test key is sufficient.

## Supported versions

Lumière is under development and has no approved final public distribution. No version is promised security support, backports, or a disclosure timeline. Security fixes, when made, should be expected on the current development line unless the maintainer states otherwise.

## Security-sensitive areas

Reports are especially relevant for:

- bypasses of confirmation or safety gates;
- screen capture outside the approved window or failure to mask protected fields;
- credential disclosure, cross-provider credential reuse, or secrets in logs/reports;
- silent remote fallback from local-only mode;
- provider endpoint validation, redirect, proxy, or server-side request forgery issues;
- prompt injection that causes unauthorized desktop actions;
- unsafe downloads, updates, installers, model loading, or subprocess execution;
- failure reports or diagnostics containing private content.

The existence of a safety control in code or documentation is not a guarantee that it works in every Windows application or configuration.
