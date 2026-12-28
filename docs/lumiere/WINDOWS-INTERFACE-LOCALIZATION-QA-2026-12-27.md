# Windows interface languages: integration and verification handoff (27 December 2026)

**Status:** local QA candidate only. Seven interface choices do **not** mean seven speech recognizers, voices, or command grammars. This is not a release certificate, a complete UI coverage claim, a GitHub change, or a full Windows test run.

## Reproducible inputs

- QA base Git HEAD: `5491432`; the newer Round 7 source fixes were present as uncommitted changes before language integration. A checkout of the commit alone is not the candidate.
- Pre-language QA checkpoint: `R7-pre-languages-20261227.zip`, SHA-256 `1ab98eeb2baef84c3e7387ebd8aba1abd066f902f9cef5f688c0d5df8a248997`. Preserve the existing working tree and the checkpoint; do not reset or discard it.
- Approved external input file: `Lumiere-Translations-20261226/translation-bundle.json`, SHA-256 `e697b56678b065ecfae34b709d520ee19c31807d567ea7ab037b0fd30f561abc`. Generated display tables are embedded, so the app must not need a developer's I: drive or the external bundle at runtime.
- The reviewed inventory has 2,071 source candidates and 14,497 values (pt-PT, en, es-ES, fr-FR, de-DE, ja-JP, zh-CN), spanning 2,266 source references in 113 files in the prior revision. 504 other inventory candidates were not promoted. Some keys are technical or have mixed roles; dividing active IDs by 2,071 is **not** a meaningful translation-completeness percentage.
- Verification commands (run from candidate root, with the path to the *approved* bundle):
  ```powershell
  python -B tools/generate_interface_catalog.py "PATH/translation-bundle.json" --check --audit
  python -B tools/verify_interface_integration.py "PATH/translation-bundle.json"
  ```
  Both are offline. The second is independent of the generator and compares the embedded Swift and C++ artifacts with all seven approved locale columns. It also checks native UI references, interpolation and printf markers, forbidden controls, and the original 19 DirectWriting classifier operands. The Windows mappings remain `delete=0x08` (Backspace), `forward-delete=0x2E` (forward Delete). English PT-PT and CJK keycaps are not proof that the app recognizes commands spoken in those languages.

## Candidate behavior and evidence

- **Scope:** app-owned Windows display text, including Settings, the tray, review/confirmation cards, status/diagnostic copy, local training, and selected provider errors. Voice, model selection, live transcripts, user/model output, the physical approval mechanism and protected internal IDs are not translated or enabled by the display preference. Windows falls back to pt-PT for a missing or invalid preference.
- **Verified artifacts:** the embedded Swift table has **341 rows × 7 = 2,387 values** (332 source IDs, 9 supplementary). The generator audited 238 literal calls and 253 indirect-reference entries with zero literal fallback; indirect forwarding and all possible UI text are not inferred from that. The native table has **248 rows × 7 = 1,736 values** (244 original IDs and 4 supplementary). Original rows exactly match all approved language columns; supplements pass structural checks. The independent scanner finds **294 direct calls to its three named lookup functions**, all resolved. The native owner's wider count (other access forms included) reported 319 references spanning 231 IDs; the counts use different definitions. Do not add the two tables and call that the number of unique translated messages.
- **Language switch:** a scoped native selector sends only `interfaceLanguage` + a decimal-string `interfaceLanguageRequestID`. It restores the prior selection until Swift confirms the persisted value. Genuine full Save/Test do not send a language change. Checked separately from full Save: the selector is refused during active voice/action, without cancelling the existing work, reloading providers or hiding the answer. Source/session checks and the Swift admission gate remain in place. The Swift owner tested persistence with separate processes and reported 47 approved Settings IDs (329 values); that is not the Win32 GUI round trip.
- **ACK and lifecycle:** `lumiere_win_ui_set_interface_language` is declared in the public C header and defined in `win_ui.cpp` (current line 7877). The Swift host calls it for bootstrap (ID 0) and after accepted/refused choices. An ID is unique for the host, not a window. An in-generation confirmed selection updates its own presentation. If the original window has closed, the **last emitted, unconsumed** ID may update only the persisted global language without opening, repopulating or dereferencing any HWND; stale/duplicate/future replies cannot override it. The standalone state header's compile-time tests cover success, refusal, stale and detached ACKs. This is not a live scheduling/race proof. The first tray may be created before bootstrap runs; a reopened form already on screen before a late detached ACK may need reopening to repaint. If queuing an ACK fails and only a duplicate is subsequently sent, the pending slot might not be rescheduled.
- **Labels and layout:** Win32 now selects Japanese/Chinese font fallbacks, wraps/adjusts critical surfaces, measures review actions and handles vertical overflow in Settings. Physical-key labels are presentation only. The approval subclass and its review-content integrity check were restored **unchanged from both base HEAD and the pre-localization R7 checkpoint**; no simulated or unverified click path was substituted. Consent is not regranted to change language. Additional gate: `win_ui.cpp:4013` updates a localized combo label by delete-then-insert; verify an insertion failure **cannot save a different device/voice by index**. Do not publish or consider device identity safe until this is proven or the failed combo/save path is guarded. `win_ui.cpp:4589` uses a fixed 580-DIP Settings width; vertical scroll does not prove accessibility in a narrow 1024-pixel, 200%-scaled work area. `updateChannelStatus` at line 4515 and an already-open tray menu can retain the previous wording until reopened.
- **Checks on the final source:** the independent bundle validator, embedded lookup checks, and `git diff --check HEAD` passed. Windows Swift frontend syntax-only parsing passed **79 changed/new files in 11 targets**. Runtime added a separate reference fixture for **61 labels × 7 locales** and updated 19 test files; the full Swift tests have not run. MSVC 2022 x64 `cl /Zs /std:c++17 /EHsc /utf-8 /DSWIFT_PACKAGE /DUNICODE /D_UNICODE /I"Sources\\CWinNative\\include" "Sources\\CWinNative\\win_ui.cpp"` completed the **entire native translation unit**, zero errors and **nine C4312 integer-to-HMENU warnings**, producing no binary. The earlier C2146 adjacent-expression errors, undeclared approval callback, and incorrect registry retain-call type were fixed. `retainRegisteredEngine` checks the registry and returns bool; the release guard is created only after that succeeds. Native syntax-only checking includes the compile-time state assertions above; it is not linking or running the application.
- **Other validation:** [engine and Settings checks](../INTERFACE-LOCALIZATION-AUDIT.md). Three negative QA cases (swapped native language order, changed reviewed label, missing referenced key) were rejected by the independent verifier in memory. All reviewer statements are component-specific: no benchmark, full linguistic certification, end-to-end enrollment, distribution, or seven-language speech capability is implied.

## Tomorrow's test sequence (not run as a full suite today)

1. Record the exact working-tree manifest/commit and compiler/SDK; build all package products and tests from that source. Confirm the clean bundle has no runtime dependence on the external translation source and does not ship personal paths or unrequested user profile files. Keep the approved artifacts unchanged.
2. Run the existing full Swift suite and project PowerShell/packaging checks; record executed/passed/failed/skipped counts and exit codes. Include `InterfaceLocalizationTests`, `ConfirmationQuestionTests`, `SubscriptionConsentAndCredentialTests`, `ChatGPTSubscriptionGeneratorTests`, `TrainingScenarioTests`, `WindowsTrainingAdmissionTests`, `WindowsAutoUpdateTests` and `WindowsSessionAssemblySettingsTests`. Repeat the prior flaky Windows cases (configuration sharing/accessibility timing); the revised loopback fixture in this working tree has not been compiled or run with the complete suite. Three native Windows Credential Manager checks (set/read/overwrite/delete, missing key, and UTF-8 round trip) are explicitly opt-in via `LUMIERE_QA_DISPOSABLE_WINCRED=1`. Only in a separate disposable Windows account approved for that test, judge these three by actual run status. A default skip, or success in the in-memory fixture, is not a native pass. Never enable the opt-in against a personal profile just to get a green count. Do not equate synthetic fixtures with GUI/end-to-end passes.
3. In an isolated Windows profile, launch the packaged app without opening Settings first. Verify fresh install/unknown stored language show pt-PT. Set each of the seven choices: capsule, tray, Settings, confirmation review, training guide and offline status should match, including after closing/reopening and restarting. Confirm a deliberately refused save and rapid successive choices cannot leave the native selector in a language not actually persisted. A stale ACK or window must not override a newer choice. For each, save a non-language setting without changing the last confirmed language.
4. Check DE/FR expansion, clipped controls and accessible names; verify JA/zh-CN glyph coverage, arrows, symbol/keycap rendering, wraps and actionable button labels. Run at 100%, 150%, and 200% Windows display scaling, narrow layout and inter-monitor move. Examples: German “Undurchsichtiger Hintergrund” (28 characters) and “Keine Stimme für Portugiesisch (Portugal) installiert” (53). Verify that long/inert target and app names, countdown expiry, and all refusal/accept buttons remain fully legible and usable by keyboard/Narrator. Record screenshots with **synthetic info only**.
5. Without a real account/model or microphone, switch the display language while unsaved text exists, while a confirmation is open, and during a synthetic action/refusal. Preserve consent, scope, redaction, ids, focus, speech preference, local-only/provider policy, physical shortcut semantics and audit codes. Neither a locale change nor an old reply should authorize an action, read private data, send anything, start listening, reload a model or claim a verified effect.
6. Obtain context-sensitive language review of uncovered strings and ambiguous labels before calling the interface translated throughout. Existing cross-review was targeted, not independent full professional/native-speaker approval of every string. Track which on-screen strings are still source/fallback language or intentionally untranslated instead of presenting a false 100%.

Full build, installation, real screen-reader/renderer checks, real microphone, model and VM were **not** part of today's integration QA. Do not publish, install, or trigger CI as part of this handoff.

## Final source checkpoint manifest (not a release)

Git base: `54914326b4ae168c9ca3b3e6f34b18015f423cda`. Previous 45-entry archive: 20 source files, 22 tests, two documents and `R7-MANIFEST.txt`. The table includes changed/added files in Sources, Tests, scripts, tools, plus Package.swift if changed. Documentation (including this very handoff) and build outputs are **intentionally excluded** from the manifest to avoid self-reference. The checkout base + these actual files together identify the local candidate.

82 tracked, 16 untracked, 98 source/test/tool paths. List SHA-256 (UTF-8 LF of rows, including final LF): 5d6f3f522a177f9fb8947e6241f5a8f725619b8f0657ba1310b2c5752876580a.
Names and SHA-256 are for actual on-disk bytes. Changes relative to the base include prior Round 7 corrections, not just localization. Documentation and build outputs are not part of this source digest.

<details><summary>Source manifest (path, status, SHA-256)</summary>

```text
Sources/CWinNative/audio.cpp	tracked	04e0516ae5d044a7b55bc22771c60b93cf9d4eab44f6e4c00a2bcaf9886d1feb
Sources/CWinNative/include/lumiere_win_native.h	tracked	1a494f77f58d8f8a17db515a149b4431fac6982e014c628b9b334f9d67fce577
Sources/CWinNative/lumiere_interface_catalog.h	untracked	fdf897a9cc9a2d4786d69eace95809d309a7168ae613344e6e8c2977a16d6146
Sources/CWinNative/lumiere_interface_language_state.h	untracked	e6b24fecaa955e08a71ba4611a82b7ccf52ef7447017c428604a855f8a37292d
Sources/CWinNative/lumiere_microphone_dialog.h	tracked	e9b118541ae08819b1cf5f1b660090ae725d0daeb11da28019df0cd372da1362
Sources/CWinNative/lumiere_ptt_capture.h	tracked	644d3ab40fbe5c387cad27c927ddc819721155ad7ef995e2cc17f1025f60eac2
Sources/CWinNative/lumiere_ptt_dialog.h	tracked	cecb1c7adaa79a61a86f39f59f4358166e88f772961a9b4f0ef93e6ea52a2e72
Sources/CWinNative/objective_progress.hpp	tracked	a5a801a9c6b4c535fd2c0a7978f51867303a44174228f0c7c68ff838e3fe1e8b
Sources/CWinNative/system.cpp	tracked	24770e69c620b20a5ce21a623d19ea9cdd7057eb052197ae68f227cd61faba71
Sources/CWinNative/win_ui.cpp	tracked	1d0c1a70efd372d16dc53af05e651537802e6129b6dcde52200b32a5bc7b5f1c
Sources/CWinUIA/uia.cpp	tracked	0470709143f8d6f644860082e560abf921f2686d0074f43ccd34eb5a0b28b317
Sources/LumiereCore/InterfaceCatalog.generated.swift	untracked	77c3d785ca75f27e43175b64f801a73ac62982242751928f3f1d127b8c4646c5
Sources/LumiereCore/InterfaceText.swift	untracked	793231f06fd1af725bd1e22d7b1303db813c474044144c36deb66c3e6aa71905
Sources/LumiereCore/Journal/MinimalActionSummary.swift	tracked	52ec394ef24442ec20c54b0432a545a3fc5bcd9e5598186ea09fa63cb7ae05e5
Sources/LumiereCore/Safety/ConfirmationQuestion.swift	tracked	fc8cda0336c7c5fe88760a8ef51176cadcc5b7327c94d59d90615bbe5d5cda82
Sources/LumierePlatform/InputAndApplications.swift	tracked	254467ec44e29ac980de840fbfafdb35c5aec10a30fa2e055baa918e4d76b91e
Sources/LumiereProviders/ChatGPT/ChatGPTSignIn.swift	tracked	1b8e4e4c9873fd887451a4eea434def374f7606914c2191ad8efed0869f165a6
Sources/LumiereProviders/ChatGPT/ChatGPTSubscriptionError.swift	tracked	2c2756d67a8c81139575fc09c31ff02566c5e2867b73e0b7efa94a96c583b4da
Sources/LumiereProviders/ClaudeCode/ClaudeCodeError.swift	tracked	f3b0c181f5b5488d277453473dc4bd44c2be269836152b3214511b318c183e91
Sources/LumiereRuntime/Configuration/AppText.swift	tracked	4dad910ad06ed7dec674dfd1b4155db5ba4a51fc56b1fc64c55f62ea77f1959a
Sources/LumiereRuntime/Configuration/ChatGPTSubscriptionSupport.swift	tracked	340dc240ad7ecf3aaa3145acc3b6edc642595063d8cd5f4ac950374eff232804
Sources/LumiereRuntime/Configuration/ClaudeCodeSubscriptionSupport.swift	tracked	5c0e0ed6df45d32298e53fdb678993a0e1d3f6d5068ea2a36c13b11956c87ce0
Sources/LumiereRuntime/Configuration/ConfigurationStore.swift	tracked	acb2512865e81e8ee1cbd9d73424f3e2337f8cfff9002d2f95ea3711b0558ab9
Sources/LumiereRuntime/Configuration/PillThemeSettings.swift	tracked	c0e1ea8562058198777ab33f82f56d4942f537bbf04d371bdf9fc12413f06504
Sources/LumiereRuntime/Configuration/ProviderConnectionStatus.swift	tracked	55606b688884bd44ae3dba38dfbf409831d7ae80a229dabdf0792112438a3a38
Sources/LumiereRuntime/Configuration/ProviderConnectionTester.swift	tracked	950da299808d2f972c6152bedca3cd80dd8c746a30e6407e4d489ed39b3a5616
Sources/LumiereRuntime/Configuration/ProviderGroups.swift	tracked	7df746f3c153d643f78de202cb6b5bcade8b037112b01439aa10c774f780a13d
Sources/LumiereRuntime/Execution/ActionExecutor.swift	tracked	b52176825b4889982526ab3c57b8b479d121fc66afd81577d0f1bd8338f92e8b
Sources/LumiereRuntime/Loop/RuntimeInterfaceNotice.swift	untracked	f8ac69afb191c12121c53a1172b9d3d650b10b36e88e49fa70e33a77353b5390
Sources/LumiereRuntime/Loop/SessionCoordinator.swift	tracked	72a07ac749e9af37ef0bc561269125dfdad3dbb53fb0ac8af81aa9a4549f023f
Sources/LumiereRuntime/Onboarding/OnboardingFlow.swift	tracked	307b59eb623ed26af764b50b130755e77f60b07d74af82387ac89f63bb63e972
Sources/LumiereRuntime/Safety/SafetyStepGate.swift	tracked	e2a2fb1c4a34696fcf7bff344dce13cfa0674686c0e9aada4dff4a6e9b2335ae
Sources/LumiereRuntime/Training/TrainingScenario.swift	tracked	bf78f1bc1f662ef5fe8dc5bdc5e09aa055ea41c6a010ecda4ef367b996a36007
Sources/LumiereTestSupport/Fakes/Providers/LoopbackFixtureWire.swift	untracked	bef95959d21f6319803e390e847f1b50dc3249f1ce7273cf39eb96524f20baef
Sources/LumiereWinApp/main.swift	tracked	a88c2cd66c18b024bf6228da644bf3bc7356bda2a4a09e848ea3e31ed26f233c
Sources/LumiereWindows/WindowsAccessibilityReader.swift	tracked	8b9ce16318fb70849013f37e49af2782f837ec37e36c737ef5493170844798d3
Sources/LumiereWindows/WindowsCredentialStore.swift	tracked	19e535b7103fb722d50649fae50157b6f62e33e607aeed730f082bce66056db8
Sources/LumiereWindows/WindowsInputDriver.swift	tracked	92bd232a7e564490f3c759d948456ce1a7da15502122c706112b55feaccb69ae
Sources/LumiereWindows/WindowsInputHostPolicy.swift	tracked	904ad503325827f9a9b89c1a4b182515c44e8655a68459bacb35d1734afe7113
Sources/LumiereWindows/WindowsOverlay.swift	tracked	7ac6c1848598a42268b119a4dfe9bf91779cd71944ff0d8e197c8633a44ddcdc
Sources/LumiereWindows/WindowsScreenSource.swift	tracked	273eae4ac0f0f55078c7b8d76aee0b67c0db104a61252ed8b6fdd5930c63e875
Sources/LumiereWindows/WindowsSessionAssembly.swift	tracked	01877c11a47b1b9f63117adbc7d28e9e8e2990c8d3000c81b0996e1355e7151c
Sources/LumiereWindows/WindowsSnapshotReadLane.swift	tracked	b694a338d1226c3805af41dbbcdb0595800b7f3a0544e3152fe1f9caf56cbadd
Sources/LumiereWindows/WindowsTextInserter.swift	tracked	8d175f63fa97a9540c5e98c6143dddd850d9fa5829c5b1dec50e2c6427f92f91
Sources/LumiereWindows/WindowsTrainingAdmission.swift	tracked	e950d91b6e60658dc9bc51f3f071250feed6eacc900ca97b1c9cfb857339500e
Sources/LumiereWindows/WindowsUpdateEngine.swift	tracked	5428b1a8ff55063251b5bc90fbd0c9fc2eec1e5b4ffa4a52cc9b008691f78f3a
Sources/LumiereWindows/WindowsUpdateNoticePolicy.swift	tracked	9acb2f9dec120ca84abb8df7eaf4af8c911396518714e78fc7d11f6180f753ad
Tests/Fixtures/local_ptt_session_fixture.cpp	tracked	989fd716fdbeadee35a466e04eb6646774b38e0a8e0e073bf4abbac222d6b80f
Tests/LumiereCoreTests/InterfaceLocalizationTests.swift	untracked	6c8b6a9659508e6be8da64cef17a68742bfe0eb2df9040b45669df7a4d8e9de0
Tests/LumiereCoreTests/Safety/ConfirmationQuestionTests.swift	tracked	7a32780ac8fa7bf3ed43e4cb1423fa8e032987181073b72a2111f6c057a38a09
Tests/LumiereCoreTests/Safety/SubscriptionConsentAndCredentialTests.swift	tracked	a0a4f9647d76a24b808f5c817074b41bcff327873b9224723b95b624baabbb9b
Tests/LumiereProvidersTests/ChatGPT/ChatGPTSubscriptionGeneratorTests.swift	tracked	3f94e3dad57f1fa40dd1909609cee67fbebf5f65e33aa8ae5d632e0e21a4249b
Tests/LumiereProvidersTests/Contracts/FreshConnectionTests.swift	tracked	e0aee62916882252a546c26e30471631a1a7fe06565bd9a906c320702457794d
Tests/LumiereProvidersTests/Contracts/LocalHTTPServer.swift	tracked	78fdba0e32b07baa26f82b33bcd0be66a92e72c16d2bab23255d4371e270be4b
Tests/LumiereRuntimeTests/Configuration/ChatGPTSubscriptionConfigurationTests.swift	tracked	02275f3497457eb82a27420844cba02a17427b9736c32e2ef71b2aa66849f8db
Tests/LumiereRuntimeTests/Configuration/ClaudeCodeSubscriptionConfigurationTests.swift	tracked	72c89ec8e6227c122cb8fdf57266d2b356a73c31f0a6000da44d6d92b2fc6903
Tests/LumiereRuntimeTests/Configuration/ConfigurationTests.swift	tracked	4323dc173c31ad8ecddb385a35ce514fc8422bb6f0dfb0d9582fdb90e7ad756b
Tests/LumiereRuntimeTests/Configuration/JevRealCallTests.swift	tracked	9ec2464f9b14e3b4582b52f0fc099fbcab41f0c806c27bb70193b304946a0b62
Tests/LumiereRuntimeTests/Configuration/LocalHTTPServer.swift	tracked	a5e4c795a4d145ecf00d6a47bfe07321f05f4496acfbfe567880b2690c4cbcde
Tests/LumiereRuntimeTests/Configuration/ModelListingTests.swift	tracked	d3769a914083752645cfa78e60ea57756a51df376cdea864e395dcf32151d60f
Tests/LumiereRuntimeTests/Configuration/ProviderConnectionTesterTests.swift	tracked	17e71ac60add446bd9105640f4905071c412f8fb9c2beeeb921fc0e34228ddb0
Tests/LumiereRuntimeTests/Configuration/ProviderGroupsTests.swift	tracked	5e6e80fd85ef2a5b375c9d4133e903a887742ca816bc49a650b55736229dc96f
Tests/LumiereRuntimeTests/Execution/ActionExecutorTests.swift	tracked	fb07b660359cb13a7936f96ac315c0499f1c51883788edf5ba27c0e991c49a2d
Tests/LumiereRuntimeTests/Execution/TimeSeekTests.swift	tracked	d268fa6744f771ac7569614f24a07c33060769b8ebfe147d75fef456361ba769
Tests/LumiereRuntimeTests/InterfaceAppTextTests.swift	untracked	5ea7e0e97680e4308bc44d5180ec0d92324d9c4048a92b82b9bfa2f88f0e794b
Tests/LumiereRuntimeTests/Loop/ContinuousLoopCoordinatorTests.swift	tracked	63608e7760c690132b9fb8b6d1d5884b654c2b3889f7e9634f32409b7a418e1b
Tests/LumiereRuntimeTests/Loop/DraftWithPlannerRulesTests.swift	tracked	0062377008c1a8a801a2e641c36bc3beb9c6ffd33391075dfd5aea7d43da3fa5
Tests/LumiereRuntimeTests/Loop/EscapeAgainHintTests.swift	tracked	6a23586cdca0e0c8fa908da23c1411ac8bb263f4ba0f045d40cb5ae0b20554a1
Tests/LumiereRuntimeTests/Loop/ImmediateStopMediaTests.swift	tracked	5a7acfdc2d64e929d412de9f6498a328a78fea0beafa66964aa082f70aa21003
Tests/LumiereRuntimeTests/Loop/ListeningReadinessTests.swift	tracked	33ca4573659fdc7c36cdb6b036bfc1ab08f9c93a233b3dbcf1040a41c9ddbc6e
Tests/LumiereRuntimeTests/Loop/LiveSpeechDirectWritingTests.swift	tracked	ca10ea58c69eb18418c82629882847f4ac38f127d0380406b8b57e750017b2d6
Tests/LumiereRuntimeTests/Loop/NewDocumentRetestLoopTests.swift	tracked	9e14afd8fb4848a6c56ad3489151983c136c6e933f1a2916ebe6f25c68ffc327
Tests/LumiereRuntimeTests/Loop/PlannerCannotTests.swift	tracked	11a9593f653640cf249dde2883dd7ad0fe2dc085143ff720fdba761037a4c1a3
Tests/LumiereRuntimeTests/Loop/SessionCoordinatorCorrectionTests.swift	tracked	47ed4b8992af1e9e2f0041ce8d09fbd13a31c21a86d8709b15f4cb154760849f
Tests/LumiereRuntimeTests/Loop/SessionCoordinatorR7Tests.swift	tracked	964696002bc17207cabff912694252131a438faf00e34ff497eb6531142fdbf3
Tests/LumiereRuntimeTests/Loop/ShortWaitLoopTests.swift	tracked	da496342ebeb6fe609931b60fe4279bcf4af46138d86e54e506670e2876f1aa5
Tests/LumiereRuntimeTests/Loop/ShortcutInterruptTests.swift	tracked	9509f7be014f55b40491a60a1117da3c086f59fad5c566a6dce3fb8323387732
Tests/LumiereRuntimeTests/Loop/TextModelRetryLoopTests.swift	tracked	f744fa944f9917c8c6c5e68dd2e375c1e973f90117ac051faef5eb5a35b815f9
Tests/LumiereRuntimeTests/Loop/TurnCompletionPresentationTests.swift	tracked	32d1f60ba01995f5798a04a5be56effefd62861843852bb58dda16e28ce2d721
Tests/LumiereRuntimeTests/Loop/VisibleMessagesTests.swift	tracked	055c45c37fdb020a938f8828fef787ab29ec2514b95711d0c1395ce685236a2c
Tests/LumiereRuntimeTests/Onboarding/GlobalShortcutGrammarTests.swift	tracked	e478687731b970df856a596b51bb79a5369206134cf528f1d1efc3113c03db08
Tests/LumiereRuntimeTests/Onboarding/OnboardingTests.swift	tracked	caa1c9b73861f33e490b0dee83c1f358911bac2df7eb95269e2dff3a86d18cbb
Tests/LumiereRuntimeTests/RuntimeDisplayFixture.swift	untracked	9bbdee6bf2305ca7c6f9f256783a0cd10fa6d6f557249b9b28bd79377b0d0bb4
Tests/LumiereRuntimeTests/Training/TrainingScenarioTests.swift	tracked	6f2cbe770675088365be488ac94737c902f0de7b3f2b93e5a481ab2559db1c0e
Tests/LumiereWindowsTests/WindowsAccessibilityReaderTests.swift	tracked	c28fe66a11c0cf436a87f86dfdcaf41edfbffee7f55e6e097a3d49899620e84e
Tests/LumiereWindowsTests/WindowsCredentialStoreTests.swift	tracked	8d5e050a109eaa455146faef5ece7a9c3e5d8a47159ae0375130a29393a7de5e
Tests/LumiereWindowsTests/WindowsInputAndTextInserterTests.swift	tracked	a43d4be1096d4f3a839f01349a8ccaa9faa7b408a74afa23095f1d7d5ab0aa5f
Tests/LumiereWindowsTests/WindowsReadOnlyGuideTests.swift	tracked	8626e1e5518ed9107f0cc9de4a55d2abd5cff1a06ced4804e52d668a5477b1b9
Tests/LumiereWindowsTests/WindowsScreenSourceTests.swift	tracked	38b80de76a42b0510a2833dbdd26931e8dd0353efc29b04e7208fe2f8c9e73c8
Tests/LumiereWindowsTests/WindowsSessionAssemblySettingsTests.swift	tracked	761289f8331ba33759096ead56880c52752a8d6d735bca25f4be3b73dcf45ab5
Tests/LumiereWindowsTests/WindowsTrainingAdmissionTests.swift	tracked	241c350b365e20bcf01c41999a35e5fd0a32eeafff15b41eab56f425e2818fca
tools/generate_interface_catalog.py	untracked	6d474870d3a6c2b9c22d3382a90917c8ed4c07997329b39c7845eaf261dc102d
tools/interface_catalog_occurrences_core.json	untracked	1a7585029f618eec207cf5b2fe95ddc08f8e6c8164daaddff0c1a0d39909e769
tools/interface_catalog_occurrences_runtime.json	untracked	72162de61b167eed95d703fdf5480eb3ef0cfd62742f6f9ab9c246b4216d6ac3
tools/interface_catalog_occurrences_settings.json	untracked	c48048da78c6d6003af15c6a0c90f63d665b8978dce760f0d1f575697ce2b8ca
tools/interface_catalog_supplement_core.json	untracked	2d9cb79738a6bd17469aaaa3f0df5d29eb5fed8418cedfb99749bd6e4488ff6d
tools/interface_catalog_supplement_windows.json	untracked	37eab468252bfa5b5b1223f7d8abf3940a924fc99111b32e51092105a0bf49e1
tools/verify_interface_integration.py	untracked	1bba02037912e00c7cb095217fd6bcefb9800f7de153512821d689277554a9c6
```
</details>
