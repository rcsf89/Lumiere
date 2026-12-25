# Reporting a failure: local reports, no automatic submission

Lumiere has no reporting server and does not send reports over the network. Users prepare a report in the app, review its full contents, then decide whether to copy it or save it as a file to share wherever they choose (for example, in an issue they open themselves).

## What the app implements

The portable component lives in `Sources/LumiereRuntime/FailureReporting/`:

- Local logging is **off** initially and only starts after explicit consent.
- On the Mac, the directory is `~/Library/Logs/Lumiere/`.
- Logs rotate across at most three 512 KB files. Turning logging off deletes those files.
- Each entry contains a date, version, area, code and short message with personal data already removed.
- The package contains the app and OS versions, language, Mac model (never the serial number), recent errors, an optional sanitized comment and a size-limited log attachment.
- `PreparedFailureReport.preview()` shows the exact JSON bytes that will be copied or saved, with a 256 KB limit.
- The app has no submission code, configurable endpoint or token. The only buttons are **Copiar relatório** (Copy report) and **Salvar como arquivo…** (Save as file…).

## Workflow

1. The user agrees to save errors locally or leaves the option off.
2. In **Relatar falha…** (Report a failure…), the app assembles the package and displays its entire contents.
3. The user copies the report or saves the JSON file.
4. Sharing is manual and optional; nothing leaves the computer without that action.

File format: `FailureReportPackage` JSON, schema version 1.
