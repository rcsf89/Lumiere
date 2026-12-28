# Windows display language: engine and catalog audit

**QA snapshot, 2026-12-27. Not a release or a claim that the complete Windows interface has been validated.**

## What is implemented

`InterfaceLanguage` accepts exactly `pt-PT`, `en`, `es-ES`, `fr-FR`, `de-DE`, `ja-JP`, and `zh-CN`. The independent `interfaceLanguage` preference defaults to European Portuguese on Windows. The preference is not a recognition language, voice, provider, model, input grammar or consent setting. A missing or invalid preference does not enable any capability. The original bilingual `appText(..., preferredLanguages:)` logic is unchanged. The new `interfaceAppText` overloads preserve the original Mac PT/EN selection.

Only explicitly migrated **display occurrences** use `InterfaceText`. Static labels use a literal or a reviewed immutable ID plus its original source. Templates use the entire original interpolation marker as an argument key. Arguments (including untrusted names, text or markup) are inserted only once, as data; they are never evaluated or looked up as catalog keys. Source/translation marker counts must match. Unknown static keys preserve the supplied source (or explicit English for English); a stale ID preserves its fallback rather than selecting a different message. Missing required format arguments produce an ellipsis, not a raw Swift expression. No lookup is performed over user input or provider output as a whole.

The compiled-in catalog is local and does not rely on a separately deployed JSON resource. Its schema is ID, reference source, then PT / EN / ES / FR / DE / JA / ZH values. Updating the frozen source does require the reviewed translation bundle; the shipped application does not.

## Reproducible, source-only verification

From the checkout root, with the original separately prepared `translation-bundle.json`:

```text
python tools/generate_interface_catalog.py "<path to translation-bundle.json>" --check --audit
```

To regenerate after auditing a new display occurrence, omit `--check`, then repeat with `--check --audit`. No app launch, compilation, device access or network is necessary. Seven reviewed locale keys, the bundle SHA-256, source/ID relationships, nonempty values, marker counts, line breaks and control characters are checked. Manifest consumers and definition files must exist under `Sources/`; each authorized ID must still refer to the literal present in its source file. Known classification operands in `DirectWriting.swift` are explicitly denied. For mixed-use words, a translated visual occurrence must never replace a parser, enum/validation operand, action ID or command. Dynamic values need a separate approved, closed projection; discovery is not a general Swift parser or blanket source-string rewrite.

Bundle SHA-256: `e697b56678b065ecfae34b709d520ee19c31807d567ea7ab037b0fd30f561abc`. Its 2,071 entries per language are **inventory candidates**, not the denominator for UI coverage. They include technical patterns and context-dependent messages. Only reviewed occurrences, a few fixed proof fixtures and explicitly curated supplements are embedded.

| Check | Result |
| --- | ---: |
| Generated presentation rows | 341 |
| Sourced from the pre-reviewed bundle | 332 |
| Additional reviewed labels (core / Windows) | 7 / 2 |
| Localized values in the generated table | 2,387 (341 × 7) |
| Recognized direct literal presentation sites | 238 |
| Audited indirect occurrence records (core / runtime / settings) | 67 / 174 / 12 |
| Unmapped direct literal sites / catalog lookups using the alternate English key | 0 / 0 |
| Explicitly denied classification IDs | 19 |

Generated Swift file SHA-256 (canonical UTF-8 / LF): `77c3d785ca75f27e43175b64f801a73ac62982242751928f3f1d127b8c4646c5`.

| Locale | Values | Empty | Different marker multiplicity or line breaks | Equal to source |
| --- | ---: | ---: | ---: | ---: |
| pt-PT | 341 | 0 | 0 | 203 |
| en | 341 | 0 | 0 | 83 |
| es-ES | 341 | 0 | 0 | 9 |
| fr-FR | 341 | 0 | 0 | 4 |
| de-DE | 341 | 0 | 0 | 7 |
| ja-JP | 341 | 0 | 0 | 10 |
| zh-CN | 341 | 0 | 0 | 2 |

The literal-fallback count concerns **only recognized explicit literal presentation calls**. It is not a count of still-untranslated native dialogs, every spoken message, every unknown runtime value, or future messages. Reference manifests and literal-site counts overlap and must not be added as unique UI counts. Closed native tables and typed semantic projections outside the generated table are separate surfaces, not included in its totals. Equal-to-source values include shared words, key names, brand terms and argument-only templates; equality is not evidence that the fallback path ran.

## Verification performed and deferred

Before the full-build deferral, the Windows Swift compiler type-checked the engine, runtime wrapper and both dedicated test files on the earlier catalog snapshot. An isolated Swift fixture on Windows checked the seven saved selections, noninterference with a speech setting in a disposable suite, lookup/fallback behavior, excluded parser keys, and reordered/inert format arguments. **That executable exercised the 302-row snapshot, not the final integrated app.** The final catalog's evidence in this document is structural/source-only. These checks do not prove radio controls or native views refresh, translations fit, speech works in seven languages, the complete Swift suite passes, or the installer is valid.

**Next QA round:** compile the complete integrated Windows candidate (including native UI) and preserve exact revision/tree identity, run `InterfaceLocalizationTests` and `InterfaceAppTextTests` alongside the new subsystem tests, then the entire test suite. Re-run the R7 configuration/credential-storage regression gates on synthetic isolated profiles; report any intermittent Windows sharing/locking errors and their native stage/code, without suppressing failures. Do not equate any previous round's totals with this candidate. In a separate authorized interactive Windows validation, switch and persist all seven interface languages, revisit native Settings and dialogs, inspect physical default-No consent and cancellation, and verify CJK font coverage, layout, mnemonics and clipping at multiple DPI settings. Confirm unchanged command words, voice/model preferences, URLs and provider identifiers, and that editing the interface language cannot enable remote services or change consent. No publication or installation is implied by these results.

### Windows Settings: save and acknowledgement

The Windows UI language is independent of speech recognition, synthesis and provider consent. The native selector sends a dedicated two-field settings message (`interfaceLanguage`, positive canonical decimal string `interfaceLanguageRequestID`). Only the seven exact language tags are accepted. A full provider form cannot overwrite a newer language choice. The Swift shell acknowledges the effective stored language, not the requested one; request ID zero is reserved for startup. Delayed or denied requests must not change provider policy, credentials, the open form or its focus. Neither the session availability fence nor the native callback lock is held during the preference-store flush.

The 47 distinct Settings message IDs reviewed in this slice match all 329 values (47 x 7) in the prepared translations. An isolated Windows Swift fixture exercised the production parser, nonce checks and preference write against a fake UI (31 input cases); a second process restored `zh-CN` and the unmodified speech selection. Those executable checks preceded the final split of the storage and admission locks. The revised Swift writer passed an isolated typecheck and all four edited Swift files passed parsing, without building or running the application. Neither this fixture nor the source checks validate the native widget or the integrated binary.

For the next integrated test run, execute `languageOnlySaveRoundTripsAllSevenCodesWithoutChangingProvidersOrSpeech`, `invalidMissingAndStaleLanguageDraftsPreserveTheSavedChoice` and `nativeLanguageOrderAcknowledgesOnlyTheLatestDurableValue`, then the full suite. On Windows, switch twice rapidly, lock/unlock before acknowledgement, close/reopen Settings, restart, and repeat with another field left unsaved. Check that the last confirmed language, unchanged speech/provider policy and unsaved controls survive as appropriate. Confirm that a refused request or a stale receipt never displays success. Verify actual CJK glyphs and layout on the packaged application.
