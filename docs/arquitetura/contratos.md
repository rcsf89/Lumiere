# Contracts: shared types and protocols

Version 1, dated 19/12/2026, with dated additions. This document specifies the types and protocols.

Each module implements a protocol defined here in its own directory. These contracts are stable: changes are additive and recorded here.

## 1. Principles

- **Swift 6**, language mode 6, with strict concurrency.
- **Public types:**
  - All are `Sendable`.
  - Values are `struct` or `enum` with `Hashable`, and also `Codable` when persisted, sent over MCP or used as fixtures.
- **Operations:**
  - Asynchronous: `async throws`.
  - Continuous: `AsyncStream` or `AsyncThrowingStream`.
  - No callbacks, `@MainActor` or singletons in portable targets.
- **Portable targets** (`LumiereCore`, `LumiereProviders`, `LumierePlatform`, `LumiereRuntime`, `LumiereTestSupport` and `lumiere-mcp`):
  - Import only `Foundation`, plus `FoundationNetworking` guarded by `#if canImport`.
  - Forbidden: AppKit, CoreGraphics, ScreenCaptureKit, AVFoundation, Speech, Security, ApplicationServices, Cocoa, os and Combine.
  - `scripts/check-portable.sh` fails CI if any of these imports appear.
- **No external dependencies.** A new dependency requires an explicit justification.
- **Language:** code, identifiers and comments are in English. The original specification called for Portuguese documentation in `docs/`; the repository documentation is now in English.
- **Tests:** use swift-testing (`import Testing`).
- **Secrets:**
  - Never use a bare `String`; use `Secret`, whose `description` is `<redacted>`.
  - Logs never print a secret or an entire HTTP body: bodies are truncated to 300 characters and redacted.
- **Coordinates:**
  - Global screen points, with the origin at the top left of the primary screen (the same convention as AX and CGEvent on macOS).
  - Whoever converts image coordinates (pixels or normalized 0–1) into points owns the conversion and must document it.

## 2. Directory map

| Directory | Contents |
|---|---|
| `Sources/LumiereCore/Model/` | Model types |
| `Sources/LumiereCore/Events/` | Events |
| `Sources/LumiereCore/Logging/` | Logging and redaction |
| `Sources/LumiereCore/Safety/` | Safety policy |
| `Sources/LumiereCore/Journal/` | Journal and undo |
| `Sources/LumiereRuntime/Execution/` | `ActionExecutor` |
| `Sources/LumiereCore/FastPath/` | Local layer without a model |
| `Sources/LumiereRuntime/Loop/` | Real-time loop coordinator (`ciclo.md`) |
| `Sources/LumiereRuntime/Planner/` | Prompt and streaming parser |
| `Sources/LumiereRuntime/Routing/` | Router and speculation |
| `Sources/LumiereRuntime/Voice/` | Voice pipeline, barge-in, TTS |
| `Sources/LumiereRuntime/Observation/` | Snapshot, diff, prefetch |
| `Sources/LumiereProviders/Contracts/` | Provider contracts |
| `Sources/LumiereProviders/Decision/` | Decision providers |
| `Sources/LumiereProviders/Generators/` | Text generators |
| `Sources/LumiereProviders/Speech/` | Cloud STT and TTS |
| `Sources/LumierePlatform/` | Protocols and `EnvironmentSecretStore` |
| `Sources/LumiereTestSupport/` | Protocol fakes, in `Fakes/<Area>/` |
| `Sources/LumiereMac/Screen/` and `Sources/LumiereMac/Accessibility/` | Screen and accessibility |
| `Sources/LumiereMac/Input/` and `Sources/LumiereMac/Apps/` | Input and apps |
| `Sources/LumiereMac/Audio/` and `Sources/LumiereMac/Speech/` | Audio and speech |
| `Sources/LumiereMac/System/` | Keychain, permissions, hardware profile |
| `Sources/LumiereMac/Overlay/` and `Sources/LumiereApp/` | Overlay and app |

Tests for each area live in `Tests/<Alvo>Tests/<Area>/`.

> Decision, 19/12/2026: Core does not depend on Platform. Composition using platform protocols (executor and loop) therefore belongs in the portable `LumiereRuntime` target above Core, Platform and Providers. Do not mirror platform protocols in Core.

## 3. LumiereCore model types (`Model/`)

Geometry, without CGRect:
- `Point`: `x` and `y`, both `Double`.
- `Size`: `width` and `height`.
- `Rect`: `origin` and `size`, plus derived `center`, `minX`, `maxX`, `minY`, `maxY`, `contains(_:)` and `intersection(_:)`.

Displays and apps:
- `DisplayID(rawValue: UInt32)`.
- `DisplayInfo`: `id`, `frame: Rect`, `scale: Double`, `isMain`.
- `AppRef`: `bundleID: String?`, `name: String`, `pid: Int32`.

Interface elements:
- `ElementID(rawValue: String)`: stable within an `AccessibilitySnapshot`. The reader maintains the mapping from ID to live handle.
- `ElementRole`, a normalized enum with `rawRole` preserved separately: `button`, `link`, `textField`, `textArea`, `checkbox`, `radio`, `menuItem`, `menu`, `menuBar`, `tab`, `list`, `row`, `cell`, `image`, `staticText`, `window`, `group`, `toolbar`, `scrollArea`, `popUpButton`, `comboBox`, `slider`, `other`.
- `ScreenElement`:
  - `id`, `role`, `rawRole`, `subrole?`;
  - `title?`, `label?` (accessibility description), `value?`, `placeholder?`, `help?`;
  - `frame: Rect?`, `isEnabled`, `isFocused`, `isSelected`;
  - `actions: [String]` (e.g. `AXPress`);
  - `parent: ElementID?`, `depth: Int`, `app: AppRef?`.
- `AccessibilitySnapshot`: `app: AppRef`, `windowTitle: String?`, `elements: [ScreenElement]`, `capturedAt: Date`, `truncated: Bool`, `focusedElement: ElementID?`, `pageFingerprint: UInt64?` (a code derived from the web page address to detect a page change; the address is not stored).

Media:
- `ImagePayload`: `data: Data`, `mimeType: String`, `pixelWidth: Int`, `pixelHeight: Int`.
- `AudioFormat`: `sampleRate: Double`, `channelCount: Int`, `encoding: .pcmFloat32 | .pcmInt16`.
- `AudioChunk`: `format`, `data: Data`, `hostTimeNanos: UInt64`.
- `AudioPayload`: `data: Data` and `mimeType: String`, for a complete audio recording (wav, mp3) as evidence.
- `ScreenFrame`:
  - `id: UInt64`, `display: DisplayID`, `capturedAt: Date`;
  - `frameInPoints: Rect`, `scale: Double`, `image: ImagePayload`;
  - `changeRatio: Double?` (0–1 relative to the preceding frame, when calculated by the producer).

Input and actions:
- `MouseButton`: `left`, `right`, `middle`.
- `Modifier`: `command`, `option`, `control`, `shift`, `function`.
- `KeyCombo`: `key: String` (canonical name: `"return"`, `"escape"`, `"tab"`, `"space"`, `"a"`, `"f5"`, `"left"`, etc., documented in an enum of valid names) and `modifiers: Set<Modifier>`. `init(key:modifiers:) throws` normalizes a known name and throws `LumiereError.invalidInput` for an unknown one.
- `ActionTarget`: `.element(ElementID)`, `.point(Point)` or `.focused`.
- `Action`, a `Codable` enum. Each case has a canonical text line for the planner and journal (see 3.1):
  - `click(target, button, count)`
  - `moveMouse(to)`
  - `drag(from, to)`
  - `scroll(target, dx, dy)`, in points
  - `typeText(text, into: ActionTarget?)`
  - `press(KeyCombo)`
  - `openApplication(name)`, accepting a name or bundle ID
  - `openURL(URL)`
  - `activate(AppRef)`
  - `performElementAction(ElementID, name)`
  - `setValue(ElementID, value)`
  - `wait(milliseconds)`
- `RiskLevel`, `Comparable`: `none < low < medium < high < blocked`.
- `ActionStep`: `id: UUID`, `action`, `rationale: String?`, `risk: RiskLevel?`, `origin: .user | .planner | .fastPath | .untrusted`, `provenance: StepProvenance?`.
- `StepProvenance` (decision, 20/12/2026): `referencedElementIDs: [ElementID]` sorted by raw value and deduplicated, `textFromScreen: Bool`, `snapshotGeneration: UInt64`. Applies to **every** origin: anyone producing a step from a snapshot (planner; local/decision router when using the snapshot) fills in provenance; `snapshotGeneration == 0` means the producer is generation-unaware. In `ActionStep` the field is optional and defaults to `nil` in the `init`; synthesized `Codable` accepts older JSON without the `provenance` key. The loop coordinator validates the `(ElementID, snapshotGeneration)` pair from `step.provenance` **before** calling the gate and uses it to derive the provenance delivered to `StepGateContext` (including `textFromScreen`, a signal of possible screen injection).
- `ActionOutcome`: `.success`, `.failed(reason)`, `.skipped(reason)` or `.cancelled`.

Conversation and state:
- `Transcript`: `id: UUID` (for the utterance), `text`, `isFinal`, `locale: String`, `confidence: Double?`, `startedAt: Date`, `updatedAt: Date`, `providerID: String`.
- `AgentState`: `idle`, `listening`, `thinking`, `acting`, `awaitingConfirmation`, `interrupted`, `error`. These match the states shown by the interface pill.
- `InterruptSource`: `voice`, `text`, `escapeKey`, `userMouse`, `userKeyboard`, `ui`, `safety`.
- `ConfirmationRequest`: `id`, `summary: String`, `risk`, `step: ActionStep`, `expiresAt: Date`.
- `Permission`: `screenRecording`, `accessibility`, `microphone`, `speechRecognition`, `inputMonitoring`.
- `PermissionStatus`: `granted`, `denied`, `notDetermined`, `restricted`, `unknown`.
  - `granted`: the permission can be used.
  - `denied`: the user or system explicitly denied access, when the API can distinguish refusal.
  - `notDetermined`: no decision or prompt yet, when the API distinguishes this state.
  - `restricted`: access is blocked by system, profile or management policy.
  - `unknown`: the API cannot distinguish refusal from no decision, or a future state is not yet mapped. Never treated as granted.
  - On macOS, `accessibility`, `screenRecording` and `inputMonitoring` use Boolean preflight APIs, so they return only `granted` or `unknown`; `microphone` and `speechRecognition` map `granted`, `denied`, `notDetermined` and `restricted` from AVFoundation/Speech, reserving `unknown` for unknown future cases. Fakes use the same defaults when not explicitly scripted.

Secrets:
- `Secret`: `init(_ value: String)` and `reveal() -> String`. Both `description` and `debugDescription` are `<redacted>`. It is not `Codable`.
- `SecretRef(name: String)`, for example `"provider.jev.apiKey"`.

Errors:
- `LumiereError: Error, Sendable`, with cases:
  - `permissionDenied(Permission)`
  - `missingCapability(String)`
  - `providerUnavailable(String)`
  - `network(String)`
  - `http(status: Int, bodyPreview: String)`, with the preview already redacted
  - `decoding(String)`
  - `timeout`
  - `cancelled`
  - `unsupported(String)`
  - `invalidInput(String)`
  - `system(operation: String, code: Int32)`, for OS service failures with an `OSStatus`/integer code, such as Keychain. `operation` is a stable, nonsensitive label (e.g. `keychain.write`). It never includes secrets, item contents, file paths or user input.
  - `elementNotFound(ElementID)`

### 3.1 Canonical action line

Text format, one action per line, in the style of Freefall:
- `click @e12`
- `click 640,380 right x2`
- `type "voos para Lisboa" @e7`
- `press cmd+t`
- `scroll @e3 0,-400`
- `open "Safari"`
- `open-url https://…`
- `wait 300`

`Action` must provide `init?(line:)`, `func validate() throws` and `var line: String { get throws }`, with round-trip tests. Its `Decodable` implementation validates the same domain and fails with `DecodingError.dataCorrupted`; an invalid line returns `nil` and invalid serialization throws `LumiereError.invalidInput`, never crashing the process. This is the language used by the planner and journal.

## 4. LumiereCore events and logging (`Events/` and `Logging/`)

- `AgentEvent`:
  - `stateChanged(AgentState)`
  - `transcript(Transcript)`
  - `stepProposed(ActionStep)`
  - `stepFinished(ActionStep, ActionOutcome)`
  - `confirmationRequested(ConfirmationRequest)`
  - `interrupted(InterruptSource)`
  - `assistantSpeech(String)`
  - `failure(LumiereError)`
- `EventBus`: an actor with `publish(_:)` and `subscribe() -> AsyncStream<AgentEvent>`. Supports multiple subscribers; a slow subscriber cannot block the others (buffer drops oldest entries).
- Logging:
  - `LogLevel`: `debug`, `info`, `notice`, `warning`, `error`.
  - `protocol LogSink: Sendable { func log(_ level: LogLevel, category: String, _ message: String) }`.
  - A portable `StderrLogSink`.
  - The `Redactor.httpBodyPreview(_:limit:)` utility, which truncates to 300 characters and masks `Bearer …`, `key=…` and known key patterns.

## 5. LumiereProviders contracts (`Contracts/`)

Identification:
- `ProviderID(rawValue: String)`, for example `"jev"`, `"gemini-decision"`, `"openai-decisions"`, `"openrouter-decisions"`.
- `ProviderKind`: `decision`, `generator`, `speechToText`, `textToSpeech`.
- `Capability`, a `String` enum:
  - decision: `decisionNoul`, `decisionChoice`, `decisionScore`, `decisionBox`;
  - input: `textInput`, `imageInput`, `audioInput`, `videoInput`, `pdfInput`;
  - generation: `textGeneration`, `streamingOutput`;
  - voice: `speechToText`, `streamingSpeechToText`, `textToSpeech`, `realtimeVoice`.
- `protocol Provider: Sendable`, with `id: ProviderID`, `kind: ProviderKind`, `displayName: String` and `capabilities: Set<Capability>`.

Decision:
- `DecisionEvidence`: `.text(String)`, `.json(String)`, `.image(ImagePayload)`, `.audio(AudioPayload)`, `.video(data: Data, mimeType: String)`.
- `NamedEvidence`: `key: String` and `value: DecisionEvidence`. Order matters.
- `DecisionQuestion`: `instructions: String`, `criteria: String?` and `kind`, which may be:
  - `.noul`;
  - `.choice(options: [ChoiceOption], allowNone: Bool)`, where `ChoiceOption` has `key` and `label`, in that order;
  - `.score`;
  - `.box(imageEvidenceKey: String)`.
- `DecisionRequest`: `evidence: [NamedEvidence]`, `questions: [String: DecisionQuestion]`, `modelOverride: String?`, `timeout: Duration?`.
- `DecisionAnswer`:
  - `.noul(Double)` with P(yes) between 0 and 1;
  - `.choice(key: String?, scores: [String: Double])`, where nil means “none”;
  - `.score(Double)`;
  - `.box(Rect, confidence: Double?)`, with the rectangle in normalized 0–1 image coordinates.
- `DecisionUsage`: `model: String`, `inputTokens: Int?`, `latency: Duration`, `estimatedCostUSD: Double?`.
- `DecisionResponse`: `answers: [String: DecisionAnswer]` and `usage: DecisionUsage`.
- `DecisionLimits`: `maxQuestions: Int`, `contextTokens: Int`.
- The `DecisionProvider: Provider` protocol has:
  - `var limits: DecisionLimits`;
  - `func decide(_ request: DecisionRequest) async throws -> DecisionResponse`;
  - `func warmUp() async`, which opens and keeps the HTTP/2 connection warm.
- Design rule from the measurements:
  - One call per turn, with questions batched together.
  - `state` defines the semantics of every question in a batch, so questions on different subjects go in separate requests.

Text generation (the planner writes canonical lines; v1 does not use tool calling):
- `ContentPart`: `.text(String)` or `.image(ImagePayload)`.
- `ChatMessage`: `role: .system | .user | .assistant` and `content: [ContentPart]`.
- `GenerationRequest`: `messages`, `modelOverride: String?`, `maxOutputTokens: Int?`, `temperature: Double?`, `reasoningEffort: String?`, `stopSequences: [String]`.
- `GenerationEvent`:
  - `.textDelta(String)`;
  - `.finished(GenerationUsage)`, where `GenerationUsage` has `model`, `inputTokens?`, `outputTokens?`, `timeToFirstToken: Duration?` and `total: Duration`.
- The `GeneratorProvider: Provider` protocol has `func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error>`. Cancelling the task that consumes the stream cancels the HTTP request.

Voice:
- The `SpeechToTextSession: Sendable` protocol has:
  - `var transcripts: AsyncThrowingStream<Transcript, Error> { get }`, with interim (`isFinal == false`) and final transcripts;
  - `func append(_ chunk: AudioChunk) async throws`;
  - `func finishInput() async throws`;
  - `func cancel() async`.
- The `SpeechToTextProvider: Provider` protocol has:
  - `func supportedLocales() async -> [String]`;
  - `func makeSession(locale: String, format: AudioFormat) async throws -> any SpeechToTextSession`.
- The `TextToSpeechProvider: Provider` protocol has `func synthesize(_ text: String, voice: String?, locale: String) -> AsyncThrowingStream<AudioChunk, Error>`.

Configuration and registry:
- `ProviderConfig`, `Codable`, with:
  - `id: ProviderID`, `kind`, `vendor: String`;
  - `baseURL: URL?`, `model: String`;
  - `secret: SecretRef?`;
  - `priority: Int`, `enabled: Bool`, `options: [String: String]`.
- `ProviderRegistry` (actor):
  - `register(_ provider: any Provider, priority: Int)`;
  - `func decisionProvider(requiring: Set<Capability>) -> (any DecisionProvider)?`;
  - and the equivalent for `generator`, `speechToText` and `textToSpeech`;
  - `func all() -> [ProviderDescriptor]`.
- Registry routing policy:
  - Choose the highest-priority enabled provider with all the requested capabilities.
  - If none qualifies, return nil. The caller degrades gracefully: decision support makes the process faster but never blocks it.
- `HTTPTransport`, for offline testing:
  - The portable `protocol HTTPTransport: Sendable { func send(_ request: HTTPRequest) async throws -> HTTPResponse }` protocol and `HTTPRequest` and `HTTPResponse` types.
  - `HTTPRequest` is `Codable` for fixtures and structured diagnostics, but encoding intentionally loses sensitive information: sensitive headers (`Authorization`, `x-api-key`, `x-goog-api-key`, `Cookie`, `Proxy-Authorization` and names containing the credential fragments already used for redaction) are written as `<redacted>`. Other header values still pass through `Redactor`. The body is preserved for fixtures; the encoded form is not automatically safe to log if the body contains user data. The real transport uses the in-memory value rather than a decoded copy; therefore a request decoded with `<redacted>` must not be sent again.
  - `URLSessionTransport`, with one reused `URLSession` and HTTP/2.
  - A streaming method, `func stream(_:) -> AsyncThrowingStream<Data, Error>`, for SSE.

## 6. LumierePlatform protocols

- `PermissionsProvider`:
  - `status(_ p: Permission) async -> PermissionStatus`;
  - `request(_:) async -> PermissionStatus`;
  - `openSystemSettings(for:) async`.
- `ScreenSource`:
  - `displays() async throws -> [DisplayInfo]`;
  - `capture(_ config: CaptureConfiguration) async throws -> ScreenFrame`;
  - `frames(_ config: CaptureConfiguration) -> AsyncThrowingStream<ScreenFrame, Error>`, with a change gate: emits only when `changeRatio` exceeds the threshold;
  - `setActivity(_ level: CaptureActivity) async`, with `.idle` (minimum fps: the stream stays alive at about 0.2 fps rather than pausing; callers wanting zero work call `stop()`) and `.active` (high fps, e.g. 12).
  - `CaptureConfiguration`: `display: DisplayID?`, `maxDimension: Int`, `format: .jpeg(quality) | .png`, `idleFPS`, `activeFPS`, `changeThreshold`, `excludeOwnWindows: Bool`, `showsCursor: Bool`.
- `AccessibilityReader` (reading and acting through AX have one owner on the platform because they share the handle cache):
  - `frontmostApplication() async throws -> AppRef?`;
  - `frontmostResolution() async throws -> FrontmostResolution` (addition, 19/12/2026), with `.external(AppRef)`, `.ownProcess(AppRef)` and `.unknown`. The protocol provides a default implementation that translates `nil` from `frontmostApplication()` into `.unknown`;
  - `snapshot(_ query: AccessibilityQuery) async throws -> AccessibilitySnapshot`;
  - `element(at: Point) async throws -> ScreenElement?`;
  - `element(at: Point, in app: AppRef) async throws -> ScreenElement?` (addition, 19/12/2026): hit-testing scoped to `app` only. Prefer this form when the target app is known. The default implementation filters the result of `element(at:)` by owner;
  - `pin(_ approved: ScreenElement) async throws -> ScreenElement` (20/12/2026): binds an approved element to its live handle without rereading the tree. Also accepts the element from a previous `pin`: it checks the same handle and retains the ID;
  - `pin(_ approved: ScreenElement, at point: Point) async throws -> ScreenElement` (addition, 20/12/2026): the same operation, also checking that a click at `point` still hits this element. If another element is in front, throws `ApprovedElementError.covered`. The default implementation combines `pin` with `element(at:)`. In the Mac reader, “in front” includes a window from another app that comes first in the window list at the point, excluding our own windows, the menu bar and the transparent Dock layer (20/12/2026);
  - `perform(_ actionName: String, on: ElementID) async throws`. Once the action has been sent, only “unsupported action” counts as an app refusal (`LumiereError.invalidInput`). No reply in time is `LumiereError.timeout`. Any other error, such as “invalid element” or a generic failure, throws `AccessibilityActionError.unconfirmed(id, action:)`: the action may already have happened. Errors before dispatch are unchanged. In the Mac reader, actions wait up to 400 ms and reads still use 80 ms (20/12/2026);
  - `setValue(_ value: String, on: ElementID) async throws`;
  - `focus(_ element: ElementID) async throws`;
  - `changes(for app: AppRef?) -> AsyncStream<AccessibilityChange>`.
  - `AccessibilityQuery`: `app: AppRef?` (nil = foreground), `maxElements`, `maxDepth`, `interactiveOnly: Bool`, `includeOffscreen: Bool`, `roles: Set<ElementRole>?`. The keyboard-focused element always appears in the snapshot, even outside filters and limits, except when `maxElements` is 0 (20/12/2026).
  - **Act only on the approved element.** An `ElementID` is merely the read order in a snapshot; it can identify a different control on the next read. Consequently:
    - `pin` rereads only that element and compares it with the approved one (`ElementIdentity`: role, subrole, title, label, application and approximate position and size; `placeholder` and `help` when there is no title or label; also the value for unnamed text). `ElementIdentity.mismatch(approved:live:approvedValueIsRedacted:)` accepts an approved value masked by the observer. If the element disappeared or changed, it throws `ApprovedElementError.vanished` or `.changed` and sends nothing to the screen;
    - the returned element contains current attributes and an ID valid for that handle in `perform`, `setValue` and `focus`, even if a later snapshot reuses the approved ID;
    - the default protocol implementation refuses with `LumiereError.unsupported`;
    - in `LumiereRuntime`, `StepExecutor.executeStep(_ step: ActionStep, approvedTarget: ScreenElement?) async -> ActionExecutionResult` receives the same element the gate evaluated: the referenced element, or the focused element for keyboard input. A step referencing an element without carrying it is refused. With `targetChanged == true` in the result, the coordinator observes and decides again, at most once;
    - `StepExecutor.executeStep(_:approvedTarget:approvedDropTarget:approvedApplication:)` (addition, 20/12/2026) also carries the element at a drag destination and the app that was in the foreground when the gate evaluated the step. The default implementation calls the short form;
    - **Keyboard:** typing, pasting (Cmd+V) and pressing keys without Cmd or Ctrl require an approved, focused element. Other Cmd or Ctrl shortcuts require only the approved foreground app. If focus is unknown, these remain high risk and require confirmation. Before each key or group of keys, the final check ensures the approved element's app is still in the foreground. If another app became active, stop without restoring focus or repeating input already sent (20/12/2026). Newline and Tab are sent as individual Return and Tab keys, checking focus again before the next segment. In multiline text, such as a note, Tab becomes text and focus stays put. Other control characters (U+0000 through U+001F and U+007F) are refused in `typeText`, by the gate (`SafetyReason.controlCharacter`, absolute block) and by the executor; nothing is typed (20/12/2026);
    - **Accessibility click:** a `AXPress` that times out or receives `AccessibilityActionError.unconfirmed` does not become a physical click. The step fails with `effectApplied == true` and a fresh screen observation decides what follows. A physical click only replaces an `AXPress` that the app refused (“unsupported action”) or that failed before dispatch (decision, 20/12/2026). The same holds for `performElementAction`, which never repeats an action (20/12/2026);
    - **Refuse before asking:** anything already known to be disallowed is refused before asking for confirmation, with a message in Portuguese.
  - **The app's own process (issue #5).** No implementation sends an AX request to Lumiere's own process. A request to its own PID is handled in-process on the caller's thread, which took AppKit and SwiftUI off the main thread in the “Teste final” freeze. For the app's own process the contract is:
    - `frontmostApplication()` returns `nil` and `frontmostResolution()` returns `.ownProcess`. This preserves compatibility for `nil`, but callers needing to distinguish “self” from “unknown” use `frontmostResolution()`. This includes `ScreenObserver`, which supplies the gate's `focusedApp`;
    - `snapshot` targeting the app itself, explicitly or via foreground resolution, returns an **empty** snapshot of the app (`elements == []`, `focusedElement == nil`) without requiring permission, and drops previous handles;
    - untargeted `element(at:)` *fails closed*: if **any** of the app's visible windows contains the point, it returns a synthetic self-owned surface without AX. Z-order and layer do not matter. This surface has `rawRole == "AXWindow"`, `app` equal to the app itself, `isEnabled == false` and no handle, so actions on it return `elementNotFound`. Global hit-testing runs only if no window belonging to the app contains the point;
    - `element(at:in:)` targeting the app itself returns the same synthetic surface without AX. For an external app the request goes only to that PID;
    - `element(at:in:)` answers which element **of that app** occupies the point, not what a click there would hit. Our own window over the point does not appear in that answer. Validating a coordinate click also requires knowing whether our own UI covers the point, a fact the reader does not report;
    - `perform`, `setValue` and `focus` on a handle owned by this process return `LumiereError.unsupported`;
    - `changes(for: próprio)` ends immediately; the stream for all apps never observes the app's own PID.
- `InputDriver`:
  - `execute(_ primitive: InputPrimitive) async throws`, where `InputPrimitive` is one of `moveMouse(to)`, `mouseDown(button, at)`, `mouseUp(button, at)`, `click(button, at, count)`, `scroll(at, dx, dy)`, `press(KeyCombo)`, `typeText(String)`.
  - `var userActivity: AsyncStream<UserInputEvent> { get }`, containing only actual user input; agent-injected events are tagged and filtered. `UserInputEvent`: `escapePressed(Date)`, `mouseMoved`, `mouseClicked`, `keyPressed`.
  - Requirement: the stream consumer sees two Esc presses in 1 s, and the executor stops everything.
- `ApplicationController`:
  - `open(application: String) async throws -> AppRef`;
  - `open(url: URL) async throws`;
  - `activate(_ app: AppRef) async throws`;
  - `runningApplications() async throws -> [AppRef]`.
- `AudioInput`:
  - `start(_ config: AudioInputConfiguration) async throws -> AsyncThrowingStream<AudioChunk, Error>`;
  - `stop() async`;
  - `var level: AsyncStream<Float> { get }`, RMS from 0 to 1, for the "ouvindo" animation.
  - `AudioInputConfiguration`: `format: AudioFormat?` and `voiceProcessing: Bool`, which enables AEC.
- `AudioOutput`:
  - `play(_ chunks: AsyncThrowingStream<AudioChunk, Error>) async throws`;
  - `stop() async`;
  - `var isPlaying: Bool { get async }`.
- `Overlay`:
  - `show(state: AgentState, detail: String?) async`;
  - `highlight(_ rect: Rect, style: HighlightStyle) async`;
  - `showPointerIntent(at: Point) async`;
  - `requestConfirmation(_ request: ConfirmationRequest) async -> Bool`, returning false on timeout;
  - `hide() async`.
- `SecretStore`:
  - `secret(for ref: SecretRef) async throws -> Secret?`;
  - `setSecret(_ secret: Secret, for ref: SecretRef) async throws`;
  - `removeSecret(for ref: SecretRef) async throws`.
  - Included portable implementation: `EnvironmentSecretStore`, mapping `SecretRef` to environment variables (`provider.jev.apiKey` → `LUMIERE_TYPESAFE_API_KEY`, `provider.gemini.apiKey` → `LUMIERE_GEMINI_API_KEY`, `provider.openrouter.apiKey` → `LUMIERE_OPENROUTER_API_KEY`, `provider.quebragalho.apiKey` and `provider.quebragalho-anthropic.apiKey` → `LUMIERE_QUEBRAGALHO_API_KEY`, `provider.opencode.apiKey` → `LUMIERE_OPENCODE_API_KEY`, `provider.openai.apiKey` → `OPENAI_API_KEY`, `provider.anthropic.apiKey` → `ANTHROPIC_API_KEY`). The four old, unprefixed TypeSafe, Gemini, OpenRouter and QuebraGalho names are not read. Writing to the store throws `unsupported`.
- `HardwareProfileProvider`:
  - `current() async -> HardwareInfo`.
  - `HardwareInfo`: `chip: String`, `architecture: String`, `physicalMemoryBytes: UInt64`, `performanceCores: Int?`, `efficiencyCores: Int?`, `hasNeuralEngine: Bool`, `osName: String`, `osVersion: OperatingSystemVersion` or a portable equivalent.

## 7. LumiereTestSupport

A portable target used only by tests, with a fake for each protocol:
- `FakeScreenSource` emits scripted frames.
- `FakeAccessibilityReader` loads snapshots from JSON fixtures and records received actions.
- `FakeInputDriver` records primitives and simulates user events.
- `FakeApplicationController`.
- `FakeAudioInput` reads a WAV fixture.
- `FakeAudioOutput`.
- `FakeOverlay` records states and supplies scripted confirmation responses.
- `InMemorySecretStore`.
- `FakeHardwareProfile`.
- `FakeDecisionProvider` and `FakeGeneratorProvider` use scripted rules and configurable simulated latency.
- `FakeSpeechToText` emits scripted interim and final transcripts.
- `MockHTTPTransport` responds by URL and body and records requests.

Fixtures live in `Tests/Fixtures/`. Include at least one realistic AX snapshot: a Mail window with about 40 elements.

## 8. Package.swift and CI

- `LumiereTestSupport` (portable) depends on Core, Providers and Platform.
- `LumiereRuntime` (portable), exported as a library, depends on Core, Platform and Providers and contains the high-level composition.
- Portable test targets: `LumiereCoreTests`, `LumiereProvidersTests`, `LumierePlatformTests` and `LumiereRuntimeTests`; `LumiereMacTests` runs only on macOS.
- `scripts/check-portable.sh` checks for forbidden imports in portable targets and exits with an error on a match.
- CI: build and test on macOS; on Linux build/test only portable targets; `check-portable.sh` runs on both.

## 9. Contract quality criteria

1. `swift build` and `swift test` pass, and CI is green on macOS and Linux.
2. No forbidden imports in portable targets.
3. No concurrency warnings in Swift 6 mode.
4. Every protocol has a fake in TestSupport and at least one test exercising it.
5. Tests cover `Action` ↔ canonical-line round trips (at least 25 cases including quotes and pt-BR Unicode); `Codable` for model types; `ProviderRegistry` routing policy; and redaction by `Secret` and `Redactor`.
6. Every public type and protocol has a short documentation comment.
