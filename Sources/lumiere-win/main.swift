import Foundation
import WinSDK
import LumiereCore
import LumierePlatform
import LumiereProviders
import LumiereRuntime
import LumiereWindows

let arguments = Array(CommandLine.arguments.dropFirst())

// Training does not initialise the desktop at all. Even malformed dry-run
// invocations fail in the strict simulator parser, never fall through to real input.
if arguments.first != "vision-qa" && arguments.first != "train" && arguments.first != "local-speech-status" && !(arguments.first == "run" && requestsTraining(arguments)) {
    enablePerMonitorV2DPIAwareness()
}

do {
    let code = try await run(arguments)
    exit(Int32(code))
} catch {
    FileHandle.standardError.write(Data("lumiere-win: \(error)\n".utf8))
    exit(1)
}

struct CLIError: Error, CustomStringConvertible {
    var description: String
}

func run(_ arguments: [String]) async throws -> Int {
    guard let command = arguments.first else {
        printUsage()
        return 2
    }
    let rest = Array(arguments.dropFirst())
    switch command {
    case "vision-qa":
        return try syntheticVisionQA(rest)
    case "probe":
        return try await probe(rest)
    case "screenshot":
        return try await screenshot(rest)
    case "run":
        return try await runAgent(rest)
    case "train":
        return train(rest)
    case "hardware":
        return try await hardware(rest)
    case "permissions":
        return try await permissions(rest)
    case "secrets":
        return try await secretsCommand(rest)
    case "speak":
        return try await speak(rest)
    case "local-speech-status":
        guard rest.isEmpty else { throw CLIError(description: "local-speech-status accepts no arguments") }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(WindowsLocalSpeechPreflight.status())
        print(String(decoding: data, as: UTF8.self))
        return 0
    case "help", "--help", "-h":
        printUsage()
        return 0
    default:
        FileHandle.standardError.write(Data("unknown command: \(command)\n".utf8))
        printUsage()
        return 2
    }
}

func printUsage() {
    print("""
    lumiere-win — Lumiere agent for Windows (vision + UI Automation loop)

    Usage:
      lumiere-win probe
      lumiere-win screenshot --output frame.png [--display N] [--max-dimension N]
                                [--format png|jpeg] [--quality FLOAT]
      lumiere-win vision-qa fixtures|demo|grounding|score (synthetic geometry; stdin only for score)
      lumiere-win run "<task>" [options]
      lumiere-win train [--scenario text|navigation|sensitive | --actions-file ABSOLUTE_LOCAL_PATH]
      lumiere-win hardware
      lumiere-win permissions
      lumiere-win secrets <set|status|delete> <name> [value]
      lumiere-win speak "<text>" [--locale pt-PT|pt-BR|en-US]
      lumiere-win local-speech-status      report local STT eligibility in this executable; no microphone or inference

    Run options:
      --model MODEL                 explicit vision model (no environment fallback)
      --base-url URL                explicit HTTPS service, or HTTP on loopback only
      --api-key-env NAME            use only this named key for remote HTTPS; forbidden for a local model
      --steps N                     max steps (default 10)
      --display N                   only for screenshot; run refuses it until accessibility is monitor-scoped
      --app-pid N                   pin one unambiguous foreground window of that process (otherwise one foreground window per step)
      --start-delay SECONDS         wait before step 1 (front the target window meanwhile)
      --max-dimension N             longest screenshot side in pixels (default 1568)
      --format jpeg|png             screenshot format (default jpeg with a model, png otherwise)
      --quality FLOAT               JPEG quality 0.05...1.0 (default 0.85)
      --dry-run                     offline training alias (no screen, provider or real input);
                                    accepts only --scenario OR --actions-file and a discarded task
      --action-summary              local aggregate footer, without action arguments or screen data
      --actions-file FILE           take canonical action lines from FILE instead of a model
      --response-file FILE          take one model reply per line from FILE instead of a model
      --save-frames DIR             save each step screenshot into DIR
      --overlay                     show the native pill/highlight/pointer overlay and confirm
                                    on it instead of the terminal y/N prompt
      --runtime                     run the task through WindowsSessionAssembly
                                    (SessionCoordinator + router + observer + executor);
                                    cannot be combined with --dry-run/--actions-file/--response-file

    Diagnostic screenshot exports a monitor image locally and may contain private content.
    The agent never uses that diagnostic capture or a whole-desktop accessibility tree.

    Every step passes the Core safety gate before execution; steps the gate
    marks for confirmation ask y/N on the terminal (or on the overlay pill
    with --overlay). Press Esc twice during `run` to interrupt the loop.
    """)
}

func flagValue(_ name: String, in arguments: [String]) -> String? {
    for index in arguments.indices where arguments[index] == name {
        if index + 1 < arguments.count { return arguments[index + 1] }
    }
    return nil
}

func scopedAppArgument(_ args: [String]) throws -> AppRef? {
    guard let value = try WindowsCaptureScope.positiveOption("--app-pid", in: args) else { return nil }
    guard let pid = Int32(exactly: value) else { throw CLIError(description: "--app-pid is out of range") }
    return AppRef(bundleID: nil, name: "pid-\(pid)", pid: pid)
}

func makeCaptureConfiguration(_ arguments: [String]) throws -> CaptureConfiguration {
    let display = try WindowsCaptureScope.positiveOption("--display", in: arguments).map { DisplayID(rawValue: $0) }
    let maxDimension = flagValue("--max-dimension", in: arguments).flatMap { Int($0) } ?? 1568
    return CaptureConfiguration(
        display: display,
        maxDimension: maxDimension,
        format: .png,
        idleFPS: 1,
        activeFPS: 2,
        changeThreshold: 0,
        excludeOwnWindows: false,
        showsCursor: false
    )
}

func probe(_ arguments: [String] = []) async throws -> Int {
    let screen = WindowsScreenSource()
    let displays = try await screen.displays()
    print("displays: \(displays.count)")
    for display in displays {
        let frame = display.frame
        print("  #\(display.id.rawValue) origin=(\(Int(frame.origin.x)),\(Int(frame.origin.y))) size=\(Int(frame.size.width))x\(Int(frame.size.height)) primary=\(display.isMain)")
    }
    let reader = WindowsAccessibilityReader(inputHostPolicy: .headless)
    print("own process ids: \(reader.ownProcessIDs.sorted())")
    switch try await reader.frontmostResolution() {
    case let .external(app):
        print("frontmost: \(app.name) (pid \(app.pid))")
    case let .ownProcess(app):
        print("frontmost: own process \(app.name) (pid \(app.pid))")
    case .unknown:
        print("frontmost: unknown")
    }
    if let summary = foregroundWindowSummary() {
        let frame = summary.frame
        print("foreground window (Win32): \"\(summary.title)\" origin=(\(Int(frame.origin.x)),\(Int(frame.origin.y))) size=\(Int(frame.size.width))x\(Int(frame.size.height))")
    }
    let scopedApp = try scopedAppArgument(arguments)
    // The very reading a session makes, with its cost and what it was made of.
    var query = ScreenObserverConfiguration().snapshotQuery
    query.app = scopedApp
    let started = ContinuousClock.now
    if let snapshot = try? await reader.snapshot(query) {
        let elapsed = ContinuousClock.now - started
        let roles = Dictionary(grouping: snapshot.elements, by: \.rawRole).mapValues(\.count).sorted { $0.value > $1.value }
        print("uia reading: \(elapsed.formatted(.units(allowed: [.milliseconds]))) \(roles.map { "\($0.key)=\($0.value)" }.joined(separator: " "))")
        print("uia snapshot: app=\(snapshot.app.name) elements=\(snapshot.elements.count) truncated=\(snapshot.truncated) focused=\(snapshot.focusedElement?.rawValue ?? "none")")
        for element in snapshot.elements.prefix(60) {
            guard let frame = element.frame else { continue }
            let secure = element.subrole == "AXSecureTextField" ? " PASSWORD" : ""
            let focused = element.isFocused ? " FOCUSED" : ""
            let valueText = element.value.map { " value=\"\($0.prefix(60))\"" } ?? ""
            print("  @\(element.id.rawValue) \(element.role.rawValue) \"\(element.title ?? "")\" origin=(\(Int(frame.origin.x)),\(Int(frame.origin.y))) size=\(Int(frame.size.width))x\(Int(frame.size.height))\(valueText)\(secure)\(focused)")
        }
    } else {
        print("uia snapshot: unavailable")
    }
    let controller = WindowsApplicationController()
    let apps = try await controller.runningApplications()
    print("running applications: \(apps.count)")
    for app in apps.prefix(10) {
        print("  pid \(app.pid): \(app.name)")
    }
    return 0
}

func screenshot(_ arguments: [String]) async throws -> Int {
    guard try scopedAppArgument(arguments) == nil else {
        throw CLIError(description: "screenshot does not implement --app-pid; no capture taken")
    }
    guard let output = flagValue("--output", in: arguments) ?? flagValue("-o", in: arguments) else {
        FileHandle.standardError.write(Data("screenshot requires --output PATH\n".utf8))
        printUsage()
        return 2
    }
    let format = screenshotFormat(arguments)
    let quality = screenshotQuality(arguments)
    var config = try makeCaptureConfiguration(arguments)
    config.format = format == "jpeg" ? .jpeg(quality: quality) : .png
    let screen = WindowsScreenSource()
    let frame = try await screen.capture(config)
    try frame.image.data.write(to: URL(fileURLWithPath: output))
    print("wrote \(output) (\(frame.image.pixelWidth)x\(frame.image.pixelHeight), \(frame.image.data.count) bytes, \(format))")
    return 0
}

func screenshotFormat(_ arguments: [String]) -> String {
    switch flagValue("--format", in: arguments)?.lowercased() {
    case "jpeg", "jpg": return "jpeg"
    case "png": return "png"
    default: return "png"
    }
}

func screenshotQuality(_ arguments: [String]) -> Double {
    guard let raw = flagValue("--quality", in: arguments), let value = Double(raw) else { return 0.85 }
    return min(1.0, max(0.05, value))
}

func requestsTraining(_ arguments: [String]) -> Bool {
    // Treat common malformed spellings as a training request and reject them in
    // the strict parser, instead of unexpectedly executing a real run.
    arguments.contains {
        let item = $0.lowercased()
        return item == "--dry-run" || item.hasPrefix("--dry-run=")
            || item == "--scenario" || item.hasPrefix("--scenario=")
    }
}

/// The simulator reads no preferences, models, screen or microphone. Its optional
/// file is the only explicit external input, and is restricted to an ordinary local disk path.
func train(_ arguments: [String], legacyDryRun: Bool = false) -> Int {
    do {
        let options = try TrainingOptions.parse(arguments, legacyDryRun: legacyDryRun)
        if let scenario = options.scenario {
            print(try TrainingPlanPreview.make(scenario).localText)
            return 0
        }
        let text = try options.actionsFile.map(readTrainingFile) ?? TrainingPreview.example
        let preview = try TrainingPreview.inspect(text)
        print(preview.localText)
        return preview.malformed == 0 ? 0 : 2
    } catch TrainingError.invalidOptions {
        print("Treino: utiliza train [--scenario text|navigation|sensitive OU --actions-file CAMINHO_LOCAL_ABSOLUTO]. Outros parâmetros são recusados.")
    } catch {
        // Never echo a file path, input line or OS/provider diagnostic in the simulation.
        print("Treino não iniciado: cenário inválido ou ficheiro local ilegível/acima do limite.")
    }
    return 2
}

func readTrainingFile(_ path: String) throws -> String {
    let prefixes = try TrainingOptions.localDrivePrefixes(path)
    guard let root = prefixes.first, let localPath = prefixes.last else { throw TrainingError.invalidFile }
    let driveType = (Array(root.utf16) + [0]).withUnsafeBufferPointer { GetDriveTypeW($0.baseAddress) }
    guard driveType == UINT(DRIVE_FIXED) else { throw TrainingError.invalidFile }
    // Refuse mapped/remote storage, junctions and links. These checks are a conservative
    // preflight, not a proof against concurrent filesystem replacement.
    for (index, prefix) in prefixes.enumerated() {
        let attributes = (Array(prefix.utf16) + [0]).withUnsafeBufferPointer { GetFileAttributesW($0.baseAddress) }
        guard attributes != DWORD.max, attributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT) == 0 else {
            throw TrainingError.invalidFile
        }
        let directory = attributes & DWORD(FILE_ATTRIBUTE_DIRECTORY) != 0
        guard directory == (index < prefixes.count - 1) else { throw TrainingError.invalidFile }
    }
    let attributes = try FileManager.default.attributesOfItem(atPath: localPath)
    guard attributes[.type] as? FileAttributeType == .typeRegular,
          let size = attributes[.size] as? NSNumber, size.uint64Value <= UInt64(TrainingPreview.maxBytes) else {
        throw TrainingError.invalidFile
    }
    let file = try FileHandle(forReadingFrom: URL(fileURLWithPath: localPath))
    defer { try? file.close() }
    // A file growing after preflight cannot make the reader allocate unbounded memory.
    var bytes = Data()
    while bytes.count <= TrainingPreview.maxBytes,
          let chunk = try file.read(upToCount: min(4096, TrainingPreview.maxBytes + 1 - bytes.count)),
          !chunk.isEmpty {
        bytes.append(chunk)
    }
    guard bytes.count <= TrainingPreview.maxBytes, let text = String(data: bytes, encoding: .utf8) else {
        throw TrainingError.invalidFile
    }
    return text
}

func runAgent(_ arguments: [String]) async throws -> Int {
    if requestsTraining(arguments) { return train(arguments, legacyDryRun: true) }
    // First positional argument is the task; flag values (e.g. --model X) are not.
    let valueFlags: Set<String> = [
        "--model", "--base-url", "--api-key-env", "--steps", "--display",
        "--max-dimension", "--save-frames", "--actions-file", "--response-file",
        "--app-pid", "--output", "-o", "--start-delay", "--format", "--quality", "--locale",
    ]
    var taskIndex: Int?
    var scanIndex = 0
    while scanIndex < arguments.count {
        let argument = arguments[scanIndex]
        if valueFlags.contains(argument) {
            scanIndex += 2
            continue
        }
        if argument.hasPrefix("-") {
            scanIndex += 1
            continue
        }
        taskIndex = scanIndex
        break
    }
    guard let taskIndex else {
        FileHandle.standardError.write(Data("run requires a task argument\n".utf8))
        printUsage()
        return 2
    }
    let task = arguments[taskIndex]
    // GUI-only, local display commands must not accidentally reach the separate
    // CLI model/action path, even when the marker's arguments are malformed.
    if WindowsLatencyCommand.parse(task) != nil || WindowsTypedPlanPreview.parse(task) != nil {
        FileHandle.standardError.write(Data("This local display command is available only in the Windows invocation bar.\n".utf8))
        return 2
    }
    let flags = Array(arguments[..<taskIndex]) + Array(arguments[(taskIndex + 1)...])
    if UnverifiedUndoPolicy.isExplicitRequest(task) {
        print(UnverifiedUndoPolicy.refusalMessage)
        return 1
    }
    if flags.contains("--runtime") {
        guard try WindowsCaptureScope.positiveOption("--display", in: flags) == nil,
              try scopedAppArgument(flags) == nil else {
            throw CLIError(description: "--runtime cannot enforce --display or --app-pid; no session started")
        }
        return try await runRuntime(task: task, flags: flags)
    }
    let maxSteps = flagValue("--steps", in: flags).flatMap { Int($0) } ?? 10
    guard maxSteps > 0 else { throw CLIError(description: "--steps must be positive") }

    let hostPolicy: WindowsInputHostPolicy = flags.contains("--overlay") ? .requiresHost : .headless
    let pinnedScreen = WindowsScreenSource()
    let input = WindowsInputDriver(hostPolicy: hostPolicy)
    let controller = WindowsApplicationController(hostPolicy: hostPolicy)
    let reader = WindowsAccessibilityReader(requireWindowScopedSnapshots: true, inputHostPolicy: hostPolicy)
    let scopedApp = try scopedAppArgument(flags)
    let agentIdentity = AgentProcessIdentity(
        pids: reader.ownProcessIDs,
        processNames: ["Lumiere", "lumiere", "lumiere-win", "WindowsTerminal", "conhost", "OpenConsole"]
    )
    let capture = WindowsClassicCapture(reader: reader, agent: agentIdentity)
    defer { capture.invalidate() }
    let gate = SafetyStepGate(
        ownProcessIdentity: agentIdentity,
        preferencesStore: InMemoryConfirmationPreferencesStore(.default)
    )
    var config = try makeCaptureConfiguration(flags)
    try WindowsCaptureScope.validateAgentDisplay(config.display)

    // --overlay: native pill/highlight/pointer + on-card confirmations.
    // --runtime was handled above; here the manual vision loop gets the same
    // visual shell without the tray/hotkey/invocation (enableShell = false).
    let useOverlay = flags.contains("--overlay")
    var uiHost: WindowsUIHost?
    var overlay: WindowsOverlay?
    var pointerGuide: WindowsPointerGuide?
    let interruptMonitor = RunInterruptMonitor()
    if useOverlay {
        let host = WindowsUIHost(enableShell: false)
        let cliOverlay = WindowsOverlay(host: host)
        cliOverlay.sessionAvailabilityChanged(false)
        host.onAction = { action in
            cliOverlay.handleAction(action)
            if case .stopRequested = action {
                interruptMonitor.trigger()
            }
        }
        uiHost = host
        overlay = cliOverlay
        pointerGuide = WindowsPointerGuide(host: host)
    }
    // Esc×2 (or the overlay stop button) interrupts the loop between steps.
    let interruptWatcher = Task {
        var lastEscape: Date?
        for await event in input.userActivity {
            if Task.isCancelled { break }
            guard case let .escapePressed(at) = event else {
                lastEscape = nil
                continue
            }
            if let last = lastEscape, at.timeIntervalSince(last) <= 1.0 {
                interruptMonitor.trigger()
                break
            }
            lastEscape = at
        }
    }
    defer {
        interruptWatcher.cancel()
        uiHost?.overlayHide()
        uiHost?.stop()
    }

    var responses: [String]?
    if let responseFile = flagValue("--response-file", in: flags) {
        let text = try String(contentsOfFile: responseFile, encoding: .utf8)
        responses = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }
    var scriptedActions: [String]?
    if let actionsFile = flagValue("--actions-file", in: flags) {
        let text = try String(contentsOfFile: actionsFile, encoding: .utf8)
        scriptedActions = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }
    if responses != nil && scriptedActions != nil {
        throw CLIError(description: "--response-file and --actions-file are mutually exclusive")
    }

    let generator: OpenAICompatibleGenerator?
    let promptRedactor: PrivacyRedactor
    if responses == nil && scriptedActions == nil {
        let selection = try WindowsVisionConnection(
            endpoint: flagValue("--base-url", in: flags), model: flagValue("--model", in: flags),
            keyVariable: flagValue("--api-key-env", in: flags),
            readKey: { ProcessInfo.processInfo.environment[$0] }
        )
        generator = try selection.makeGenerator()
        promptRedactor = PrivacyRedactor(knownSecrets: selection.key.map { [$0] } ?? [])
    } else {
        generator = nil
        promptRedactor = PrivacyRedactor()
    }

    // --format defaults to jpeg when a model consumes the frames, png for
    // scripted real runs; --quality only applies to jpeg.
    let requestedFormat = flagValue("--format", in: flags)?.lowercased()
    guard requestedFormat == nil || ["png", "jpeg", "jpg"].contains(requestedFormat!) else {
        throw CLIError(description: "--format must be png or jpeg")
    }
    let captureFormat: CaptureFormat = {
        switch requestedFormat {
        case "jpeg", "jpg": return .jpeg(quality: screenshotQuality(flags))
        case "png": return .png
        default: return generator != nil ? .jpeg(quality: screenshotQuality(flags)) : .png
        }
    }()
    config.format = captureFormat

    if let framesDir = flagValue("--save-frames", in: flags) {
        try FileManager.default.createDirectory(atPath: framesDir, withIntermediateDirectories: true)
    }

    let startDelay = flagValue("--start-delay", in: flags).flatMap { Double($0) } ?? 0
    guard startDelay >= 0, startDelay <= 60 else {
        throw CLIError(description: "--start-delay must be between 0 and 60 seconds")
    }
    if startDelay > 0 {
        print("starting in \(Int(startDelay))s — front the target window now")
        try await Task.sleep(nanoseconds: UInt64(startDelay * 1_000_000_000))
    }

    var history: [String] = []
    var actionSummary: MinimalActionSummary? = flags.contains("--action-summary") ? MinimalActionSummary() : nil
    defer { if let actionSummary { print(actionSummary.localText) } }
    var stepLines = responses ?? scriptedActions ?? []
    var generation: UInt64 = 0
    var observationFailures = 0
    for step in 1...maxSteps {
        if interruptMonitor.triggered {
            print("interrupted by user (Esc twice or overlay stop)")
            return 0
        }
        await overlay?.show(state: .thinking, detail: "step \(step)")
        // A scoped run retains its pinned HWND. Otherwise a new, unique foreground window
        // is chosen per step. Both go through identical privacy coverage; no monitor capture.
        let screen = scopedApp == nil ? WindowsScreenSource() : pinnedScreen
        generation += 1
        let pair: WindowsClassicObservation
        do {
            pair = try await capture.observe(screen: screen, configuration: config,
                                             appPID: scopedApp?.pid, generation: generation)
            observationFailures = 0
        } catch {
            // Observation failure is not an empty screen: never build a
            // prompt or call the gate on a fabricated snapshot.
            observationFailures += 1
            let message = "step \(step): observation failed: \(error) (\(observationFailures)/3)"
            print(message)
            history.append(message)
            if observationFailures >= 3 {
                print("stopped after \(observationFailures) consecutive observation failures")
                return 1
            }
            continue
        }

        let frame = pair.frame
        let snapshot = pair.snapshot
        let observation: WindowsWindowObservation? = pair.window
        let frontAtObservation = observation
        if interruptMonitor.triggered { return 0 }
        try capture.validate(pair)
        if interruptMonitor.triggered { return 0 }
        if let framesDir = flagValue("--save-frames", in: flags) {
            let path = (framesDir as NSString).appendingPathComponent(String(format: "step-%02d.png", step))
            try? frame.image.data.write(to: URL(fileURLWithPath: path))
        }
        let line: String
        if let generator {
            let system = systemPrompt(frame: frame)
            // Only eligible labels leave the raw tree. The gate continues to evaluate the raw snapshot.
            let elementsText = WindowsClassicCapture.elementDirectory(snapshot, agent: agentIdentity, redactor: promptRedactor)
            let userText = history.isEmpty
                ? "Task: \(task)\n\nUI elements:\n\(elementsText)"
                : "Task: \(task)\n\nPrevious steps:\n" + history.joined(separator: "\n") + "\n\nUI elements:\n\(elementsText)\n\nReply with the next single action line, or done."
            let request = GenerationRequest(messages: [
                ChatMessage(role: .system, content: [.text(system)]),
                ChatMessage(role: .user, content: [.text(promptRedactor.redactText(userText).text), .image(frame.image)]),
            ])
            if interruptMonitor.triggered { return 0 }
            try capture.validate(pair)
            if interruptMonitor.triggered { return 0 }
            line = try await collect(generator, request)
        } else {
            guard !stepLines.isEmpty else {
                print("step \(step): no more scripted replies")
                return 1
            }
            line = stepLines.removeFirst()
        }

        let cleaned = cleanedReply(line)
        if cleaned.hasPrefix("done") {
            print("step \(step): \(cleaned)")
            return 0
        }
        guard let parsedAction = Action(line: cleaned) else {
            let message = "step \(step): unrecognized reply: \(cleaned)"
            print(message)
            history.append(message + " (reply with one canonical action line or done)")
            if generator == nil { return 1 }
            continue
        }
        do {
            try validateActionCoordinates(parsedAction, frame: frame)
        } catch {
            let message = "step \(step): rejected reply: \(error)"
            print(message)
            history.append(message)
            if generator == nil { return 1 }
            continue
        }

        // Points arrive in screenshot pixels; the gate and the executor work
        // in screen coordinates. Element targets pass through unchanged.
        let action = transformed(parsedAction, frame: frame)
        let resolved = await resolvedElement(for: action, snapshot: snapshot, reader: reader)
        let provenance = StepProvenance(
            referencedElementIDs: referencedIDs(in: action),
            textFromScreen: true,
            snapshotGeneration: generation
        )
        let coreStep = ActionStep(id: UUID(), action: action, origin: .planner, provenance: provenance)
        let assessment = ScreenInstructionDetector.assess(snapshot: snapshot)
        let secureIDs = Set(snapshot.elements.filter { $0.subrole == "AXSecureTextField" }.map(\.id))
        let focusedElement = snapshot.focusedElement.flatMap { id in snapshot.elements.first { $0.id == id } }
            ?? snapshot.elements.first(where: { $0.isFocused })
        let resolvedApp = openApplicationResolution(for: action, controller: controller)
        // The gate must see the real frontmost app, not the scoped snapshot's
        // app: while our own console is in front, focused evidence is the
        // console itself and the gate blocks instead of asking.
        let frontmostApp = (try? await reader.frontmostResolution())?.application
        let context = StepGateContext(
            snapshot: snapshot,
            focusedApp: frontmostApp,
            elementOwner: resolved?.app,
            secureElementIDs: secureIDs,
            focusedElementIsSecure: focusedElement?.subrole == "AXSecureTextField",
            screenTextInPrompt: true,
            injectionProbability: assessment.probability,
            resolvedElement: resolved,
            pointHitIsSecure: resolved?.subrole == "AXSecureTextField",
            stepProvenance: provenance,
            resolvedApplicationBundleID: resolvedApp?.path,
            resolvedApplicationDisplayName: resolvedApp?.displayName,
            applicationNameFromUserRequest: applicationNamedInTask(action, task: task),
            userRequestText: task,
            isWebPage: isBrowser(snapshot.app.name)
        )
        let decision = await gate.evaluate(step: coreStep, context: context)

        switch decision {
        case .allow:
            break
        case let .confirm(request, _, _, _):
            let approved: Bool
            var skipReason = "declined"
            if let overlay {
                approved = await overlay.requestConfirmation(request)
            } else {
                print("step \(step): confirmation needed (\(request.risk)): \(request.summary)")
                // Drop anything typed ahead (e.g. by a model press y) so the
                // answer read here is the person's, given after seeing the prompt.
                _ = FlushConsoleInputBuffer(GetStdHandle(DWORD(bitPattern: Int32(-10))))
                print("Execute? [y/N] ", terminator: "")
                let answer = (readLine() ?? "").trimmingCharacters(in: .whitespaces).lowercased()
                let expired = Date() > request.expiresAt
                approved = !expired && ["y", "yes", "sim", "s"].contains(answer)
                skipReason = expired ? "expired" : "declined by user"
            }
            guard approved else {
                actionSummary?.record(action: action, result: .skippedOrRefused, effectApplied: false)
                let message = "step \(step): confirmation \(skipReason), skipped: \(cleaned)"
                print(message)
                history.append(message)
                continue
            }
        case let .block(reason):
            let message = "step \(step): blocked by safety gate: \(reason)"
            print(message)
            history.append(message)
            // A block ends a real run. Training never reaches this live gate.
            actionSummary?.record(action: action, result: .skippedOrRefused, effectApplied: false)
            return 1
        }

        if interruptMonitor.triggered {
            actionSummary?.record(action: action, result: .interrupted, effectApplied: false)
            print("interrupted by user before executing step \(step)")
            return 0
        }
        await overlay?.show(state: .acting, detail: cleaned)
        if let elementFrame = resolved?.frame {
            await overlay?.highlight(elementFrame, style: .outline)
        }
        if let observation { try screen.validateWindow(observation) }
        await pointerTravelIfPointTarget(action, guide: pointerGuide)
        do {
            if let observation { try screen.validateWindow(observation) }
            let result = try await execute(action, snapshot: snapshot, approvedTarget: resolved, snapshotApp: scopedApp,
                observedWindow: observation ?? frontAtObservation, interruptMonitor: interruptMonitor,
                input: input, controller: controller, reader: reader)
            actionSummary?.record(action: action, result: .dispatchReturned, effectApplied: nil)
            print("step \(step): \(cleaned) -> \(result)")
            history.append("step \(step): \(cleaned) -> \(result)")
        } catch let refusal as WindowsRunRefusal {
            actionSummary?.record(action: action, result: refusal == .stopped ? .interrupted : .skippedOrRefused, effectApplied: nil)
            print("Action stopped before further input: \(refusal)")
            return refusal == .stopped ? 0 : 1
        } catch is CancellationError {
            // The synchronous physical-input fence can revoke a pending
            // primitive before the CLI's asynchronous observer sees Stop.
            actionSummary?.record(action: action, result: .interrupted, effectApplied: nil)
            print("Action stopped before further input.")
            return 0
        } catch LumiereError.cancelled {
            actionSummary?.record(action: action, result: .interrupted, effectApplied: nil)
            print("Action stopped before further input.")
            return 0
        } catch InputDispatchUncertainty.effectUnconfirmed, TextInsertionError.effectUnconfirmed {
            actionSummary?.record(action: action, result: .reportedFailure, effectApplied: nil)
            print("Input may have been partly applied. Stopped without repeating the action.")
            return 1
        } catch TextInsertionError.inputRefused, TextInsertionError.focusChanged {
            // Terminal: another method or another planner round is not
            // authorized by a refused input/focus boundary.
            actionSummary?.record(action: action, result: .skippedOrRefused, effectApplied: nil)
            print("Text input was refused. Stopped without repeating the action.")
            return 1
        } catch let refusal as InputDispatchRefusal {
            actionSummary?.record(action: action, result: .skippedOrRefused, effectApplied: nil)
            let message = switch refusal {
            case .unverifiedUndo: UnverifiedUndoPolicy.refusalMessage
            case .noEventsAccepted: "No native input events were accepted. Stopped without retry."
            default: "Action stopped: the native UI or window did not authorize input."
            }
            print(message)
            return 1
        } catch {
            actionSummary?.record(action: action, result: .reportedFailure, effectApplied: nil)
            let message = "step \(step): \(cleaned) failed: \(error)"
            print(message)
            history.append(message)
            if generator == nil { return 1 }
        }
        try await Task.sleep(nanoseconds: 400_000_000)
    }
    print("stopped after \(maxSteps) steps without done")
    return 1
}

func systemPrompt(frame: ScreenFrame) -> String {
    let imageWidth = frame.image.pixelWidth
    let imageHeight = frame.image.pixelHeight
    return """
    You control a Windows desktop to complete the user's task, one action at a time.
    Reply with exactly ONE line and nothing else: either a canonical action line, or
    done "<what was accomplished>".
    Canonical action lines (point coordinates are pixels in this screenshot, \(imageWidth)x\(imageHeight)):
      click X,Y [right|middle] [xN]        or   click @ELEMENTID
      move X,Y
      drag X1,Y1 X2,Y2
      scroll X,Y DX,DY                      or   scroll @ELEMENTID DX,DY
      type "text" [X,Y | @ELEMENTID]
      press ctrl+l | return | escape | tab | space | up | f5 (Windows keys; use ctrl, never cmd/win)
      open "AppName"
      open-url https://example.com
      wait MILLISECONDS
    Prefer element targets (@id from the element list) over guessed points when the list names the control you need.
    Pick the point at the center of the target control. After typing, press return if the task needs submission.
    """
}

func isBrowser(_ appName: String) -> Bool {
    let lowered = appName.lowercased()
    return ["chrome", "msedge", "firefox", "brave", "opera", "vivaldi", "arc"].contains { lowered.contains($0) }
}

func cleanedReply(_ reply: String) -> String {
    let lines = reply.components(separatedBy: .newlines)
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty && !$0.hasPrefix("```") }
    return lines.first ?? ""
}

func collect(_ generator: OpenAICompatibleGenerator, _ request: GenerationRequest) async throws -> String {
    var text = ""
    for try await event in generator.generate(request) {
        switch event {
        case let .textDelta(delta): text += delta
        case let .finished(usage):
            guard usage.wasCut == false else { throw GenerationCutOff() }
            return text
        }
    }
    throw GenerationCutOff()
}

func screenPoint(_ point: Point, frame: ScreenFrame) -> Point {
    WindowsCaptureScope.desktopPoint(point, rect: frame.frameInPoints,
        pixelWidth: frame.image.pixelWidth, pixelHeight: frame.image.pixelHeight)
}

func transformed(_ action: Action, frame: ScreenFrame) -> Action {
    func transformTarget(_ target: ActionTarget) -> ActionTarget {
        switch target {
        case let .point(point): return .point(screenPoint(point, frame: frame))
        case .element, .focused: return target
        }
    }
    switch action {
    case let .click(target, button, count):
        return .click(target: transformTarget(target), button: button, count: count)
    case let .moveMouse(to: point):
        return .moveMouse(to: screenPoint(point, frame: frame))
    case let .drag(from, to):
        return .drag(from: screenPoint(from, frame: frame), to: screenPoint(to, frame: frame))
    case let .scroll(target, dx, dy):
        return .scroll(target: transformTarget(target), dx: dx, dy: dy)
    case let .typeText(text, into):
        return .typeText(text: text, into: into.map(transformTarget))
    case .press, .openApplication, .openURL, .activate, .performElementAction, .setValue, .wait:
        return action
    }
}

func referencedIDs(in action: Action) -> [ElementID] {
    func id(of target: ActionTarget?) -> ElementID? {
        if case let .element(id) = target { return id }
        return nil
    }
    switch action {
    case let .click(target, _, _): return [id(of: target)].compactMap { $0 }
    case let .scroll(target, _, _): return [id(of: target)].compactMap { $0 }
    case let .typeText(_, into): return [id(of: into)].compactMap { $0 }
    case let .performElementAction(id, _): return [id]
    case let .setValue(id, _): return [id]
    default: return []
    }
}

func resolvedElement(for action: Action, snapshot: AccessibilitySnapshot, reader: WindowsAccessibilityReader) async -> ScreenElement? {
    func fromSnapshot(_ id: ElementID) -> ScreenElement? {
        snapshot.elements.first { $0.id == id }
    }
    switch action {
    case let .click(target, _, _), let .scroll(target, _, _):
        switch target {
        case let .element(id): return fromSnapshot(id)
        case let .point(point): return try? await reader.element(at: point)
        case .focused: return focusedElement(in: snapshot)
        }
    case let .typeText(_, into):
        switch into {
        case let .element(id): return fromSnapshot(id)
        case let .point(point): return try? await reader.element(at: point)
        case .focused, nil: return focusedElement(in: snapshot)
        }
    case let .performElementAction(id, _), let .setValue(id, _):
        return fromSnapshot(id)
    case let .drag(from, _):
        return try? await reader.element(at: from)
    case .press:
        return focusedElement(in: snapshot)
    default:
        return nil
    }
}

func focusedElement(in snapshot: AccessibilitySnapshot) -> ScreenElement? {
    if let focusedID = snapshot.focusedElement {
        return snapshot.elements.first { $0.id == focusedID }
    }
    return snapshot.elements.first(where: { $0.isFocused })
}

func openApplicationResolution(for action: Action, controller: WindowsApplicationController) -> WindowsApplicationController.ResolvedApplication? {
    guard case let .openApplication(name) = action else { return nil }
    return controller.resolveApplication(name)
}

func applicationNamedInTask(_ action: Action, task: String) -> Bool {
    guard case let .openApplication(name) = action else { return false }
    let needle = name.trimmingCharacters(in: .whitespaces).lowercased()
    guard !needle.isEmpty else { return false }
    let lowered = task.lowercased()
    if (" " + lowered + " ").contains(" " + needle + " ") { return true }
    return lowered.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains { $0 == needle }
}

func validateActionCoordinates(_ action: Action, frame: ScreenFrame) throws {
    func checkPoint(_ point: Point) throws {
        guard WindowsCaptureScope.containsPixel(point, width: frame.image.pixelWidth, height: frame.image.pixelHeight) else {
            throw CLIError(description: "point out of range: \(point.x),\(point.y)")
        }
    }
    func checkTarget(_ target: ActionTarget) throws {
        if case let .point(point) = target { try checkPoint(point) }
    }
    switch action {
    case let .click(target, _, count):
        try checkTarget(target)
        guard (1...10).contains(count) else {
            throw CLIError(description: "click count out of range: \(count)")
        }
    case let .moveMouse(to: point):
        try checkPoint(point)
    case let .drag(from, to):
        try checkPoint(from)
        try checkPoint(to)
    case let .scroll(target, dx, dy):
        try checkTarget(target)
        guard dx.isFinite, dy.isFinite, abs(dx) <= 10_000, abs(dy) <= 10_000 else {
            throw CLIError(description: "scroll delta out of range: \(dx),\(dy)")
        }
    case let .typeText(_, into):
        if let into { try checkTarget(into) }
    case let .wait(milliseconds):
        guard (0...60_000).contains(milliseconds) else {
            throw CLIError(description: "wait out of range: \(milliseconds)")
        }
    case .press, .openApplication, .openURL, .activate, .performElementAction, .setValue:
        break
    }
}

func execute(
    _ action: Action,
    snapshot: AccessibilitySnapshot,
    approvedTarget: ScreenElement?,
    snapshotApp: AppRef?,
    observedWindow: WindowsWindowObservation?,
    interruptMonitor: RunInterruptMonitor,
    input: WindowsInputDriver,
    controller: WindowsApplicationController,
    reader: WindowsAccessibilityReader
) async throws -> String {
    // A native undo stack has no proof of ownership by the assistant, even after confirmation.
    if UnverifiedUndoPolicy.attemptsHistoryAction(action, target: approvedTarget, snapshot: snapshot) {
        throw InputDispatchRefusal.unverifiedUndo
    }

    func snapshotElement(_ id: ElementID) throws -> ScreenElement {
        guard let element = snapshot.elements.first(where: { $0.id == id }) else {
            throw CLIError(description: "element \(id) is not in the latest snapshot")
        }
        return element
    }
    func pinnedCenter(_ id: ElementID) async throws -> (center: Point, pid: Int32?) {
        let approved = try snapshotElement(id)
        guard let frame = approved.frame else {
            throw CLIError(description: "element \(id) has no frame")
        }
        // pin(at:) re-resolves the element and hit-tests that the approved
        // element is still the one under the click point (throws .covered).
        let pinned = try await reader.pin(approved, at: frame.center)
        guard let liveFrame = pinned.frame else {
            throw CLIError(description: "element \(id) has no frame")
        }
        return (liveFrame.center, pinned.app?.pid)
    }
    func guardForeground(expectedPID: Int32?, point: Point? = nil, allowOwn: Bool = false) throws {
        let stopped = interruptMonitor.triggered || Task.isCancelled
        if stopped { throw WindowsRunRefusal.stopped }
        let covered = point.map {
            WindowsRunInputFence.covers($0, observed: observedWindow, hostPolicy: reader.inputHostPolicy)
        } ?? false
        try WindowsRunInputFence.check(stopped: interruptMonitor.triggered || Task.isCancelled,
            observed: observedWindow, foreground: WindowsRunInputFence.foreground(), requiredPID: expectedPID,
            covered: covered || (!allowOwn && reader.isOwnForegroundWindow()))
    }
    func runPrimitives(_ primitives: [InputPrimitive], approvedField: ElementID? = nil) throws {
        var held: MouseButton?
        do {
            for primitive in primitives {
                let point: Point?
                switch primitive {
                case let .click(_, at, _), let .scroll(at, _, _), let .moveMouse(at),
                     let .mouseDown(_, at), let .mouseUp(_, at): point = at
                case .press, .typeText: point = nil
                }
                try input.executeChecked(primitive) {
                    if case .typeText = primitive {
                        try verifyKeyFocus(approvedField)
                    } else if case .press = primitive {
                        try verifyKeyFocus(approvedField)
                    }
                    try guardForeground(expectedPID: snapshot.app.pid, point: point)
                }
                if case let .mouseDown(button, _) = primitive { held = button }
                if case .mouseUp = primitive { held = nil }
            }
        } catch {
            // If stopped mid-drag, undo the held button without moving, clicking, or continuing the drag.
            if let held {
                do { try input.releaseInjectedButton(held) }
                catch { throw WindowsRunRefusal.releaseUnconfirmed }
                // Only this positively dispatched mouse-down is released.
                // A failed remainder cannot grant another drag attempt.
                if (error as? WindowsRunRefusal) == .stopped || error is CancellationError ||
                    (error as? LumiereError) == .cancelled { throw error }
                throw InputDispatchUncertainty.effectUnconfirmed
            }
            throw error
        }
    }

    func verifyKeyFocus(_ approved: ElementID?) throws {
        if interruptMonitor.triggered || Task.isCancelled { throw WindowsRunRefusal.stopped }
        let current = reader.focusedElementAtDispatch()
        try WindowsRunInputFence.checkField(approved: approved, current: current?.id,
            secure: current?.subrole == "AXSecureTextField", enabled: current?.isEnabled == true)
    }

    if interruptMonitor.triggered || Task.isCancelled { throw WindowsRunRefusal.stopped }
    try WindowsRunInputFence.checkTransition(scoped: snapshotApp != nil, action: action)
    switch action {
    case let .click(target, button, count):
        let point: Point
        let expectedPID: Int32?
        switch target {
        case let .element(id):
            let pinned = try await pinnedCenter(id)
            point = pinned.center
            expectedPID = pinned.pid
        case let .point(value):
            point = value
            expectedPID = snapshot.app.pid
            if let hit = try? await reader.element(at: value), let hitPID = hit.app?.pid, hitPID != snapshot.app.pid {
                throw CLIError(description: "point is covered by another app (pid \(hitPID)); refusing click")
            }
        case .focused: throw CLIError(description: "focused click target is not supported in the vision loop")
        }
        try guardForeground(expectedPID: expectedPID)
        try runPrimitives([.click(button: button, at: point, count: count)])
        return "clicked (\(Int(point.x)),\(Int(point.y)))"
    case let .moveMouse(to: point):
        try guardForeground(expectedPID: snapshot.app.pid)
        try runPrimitives([.moveMouse(to: point)])
        return "moved"
    case let .drag(from, to):
        try guardForeground(expectedPID: snapshot.app.pid)
        try runPrimitives([
            .moveMouse(to: from),
            .mouseDown(button: .left, at: from),
            .moveMouse(to: to),
            .mouseUp(button: .left, at: to),
        ])
        return "dragged"
    case let .scroll(target, dx, dy):
        let point: Point
        let expectedPID: Int32?
        switch target {
        case let .element(id):
            let pinned = try await pinnedCenter(id)
            point = pinned.center
            expectedPID = pinned.pid
        case let .point(value):
            point = value
            expectedPID = snapshot.app.pid
            if let hit = try? await reader.element(at: value), let hitPID = hit.app?.pid, hitPID != snapshot.app.pid {
                throw CLIError(description: "point is covered by another app (pid \(hitPID)); refusing scroll")
            }
        case .focused:
            guard let frame = approvedTarget?.frame else {
                throw CLIError(description: "no focused element frame for scroll")
            }
            point = frame.center
            expectedPID = approvedTarget?.app?.pid
        }
        try guardForeground(expectedPID: expectedPID)
        try runPrimitives([.scroll(at: point, dx: dx, dy: dy)])
        return "scrolled"
    case let .typeText(text, into):
        var expectedPID: Int32?
        switch into {
        case let .element(id):
            let pinned = try await reader.pin(snapshotElement(id))
            try guardForeground(expectedPID: pinned.app?.pid)
            try await reader.focus(pinned.id)
            let fresh = try await reader.snapshot(AccessibilityQuery(app: snapshotApp, maxElements: 50, maxDepth: 10, interactiveOnly: true, includeOffscreen: false),
                selectedWindow: snapshotApp == nil ? nil : observedWindow?.token)
            // pinned.id is a reader-scoped pin ID; the fresh snapshot
            // names the same element by short ID, so compare native IDs.
            guard fresh.elements.first(where: { $0.isFocused })?.nativeID == pinned.nativeID, pinned.nativeID != nil else {
                throw WindowsRunRefusal.focusChanged
            }
            expectedPID = pinned.app?.pid
        case let .point(point):
            try runPrimitives([.click(button: .left, at: point, count: 1)])
            expectedPID = snapshot.app.pid
        case .focused, nil:
            expectedPID = approvedTarget?.app?.pid ?? snapshot.app.pid
        }
        // SendInput types into whatever is focused at send time; the guard
        // re-checks the foreground window immediately before the batch.
        try guardForeground(expectedPID: expectedPID)
        try runPrimitives([.typeText(text)], approvedField: approvedTarget?.id)
        return "typed \(text.count) characters"
    case let .press(combo):
        try guardForeground(expectedPID: approvedTarget?.app?.pid ?? snapshot.app.pid)
        try runPrimitives([.press(combo)], approvedField: approvedTarget?.id)
        return "pressed \(combo.key)"
    case let .openApplication(name):
        try guardForeground(expectedPID: nil, allowOwn: true)
        let app = try await controller.open(application: name)
        return "opened \(app.name) (pid \(app.pid))"
    case let .openURL(url):
        try guardForeground(expectedPID: nil, allowOwn: true)
        try await controller.open(url: url)
        return "opened URL"
    case let .activate(app):
        try guardForeground(expectedPID: nil, allowOwn: true)
        try await controller.activate(app)
        return "activated \(app.name)"
    case let .wait(milliseconds):
        try await Task.sleep(nanoseconds: UInt64(max(0, milliseconds)) * 1_000_000)
        return "waited \(milliseconds)ms"
    case let .performElementAction(id, name):
        let pinned = try await reader.pin(snapshotElement(id))
        try guardForeground(expectedPID: pinned.app?.pid ?? snapshot.app.pid)
        try await reader.perform(name, on: pinned.id)
        return "performed \(name)"
    case let .setValue(id, value):
        let pinned = try await reader.pin(snapshotElement(id))
        guard pinned.isEnabled, pinned.subrole != "AXSecureTextField" else { throw WindowsRunRefusal.focusChanged }
        try guardForeground(expectedPID: pinned.app?.pid ?? snapshot.app.pid)
        try await reader.setValue(value, on: pinned.id)
        return "set value"
    }
}

// MARK: - --runtime (full session pipeline)

/// Runs the task through `WindowsSessionAssembly`: SessionCoordinator +
/// TurnRouterEngine + FastPathEngine + ScreenObserver + ActionExecutor, with
/// the same safety gate and confirmation flow as the desktop app.
func runRuntime(task: String, flags: [String]) async throws -> Int {
    if flags.contains("--dry-run")
        || flagValue("--actions-file", in: flags) != nil
        || flagValue("--response-file", in: flags) != nil {
        throw CLIError(description: "--runtime cannot be combined with --dry-run, --actions-file or --response-file")
    }
    // The session pipeline resolves providers from the saved
    // ProvidersConfiguration + Credential Manager/env secrets, not from the
    // manual loop's one-shot provider flags.
    for flag in ["--model", "--base-url", "--api-key-env"] where flagValue(flag, in: flags) != nil {
        FileHandle.standardError.write(Data("note: \(flag) is ignored with --runtime; configure providers in settings or providers.json\n".utf8))
    }
    let useOverlay = flags.contains("--overlay")
    var host: WindowsUIHost?
    let box = AssemblyBox()
    if useOverlay {
        let uiHost = WindowsUIHost(enableShell: false)
        let cliOverlay = WindowsOverlay(host: uiHost, onStop: {
            Task { await box.assembly?.interrupt() }
        })
        uiHost.onAction = { action in
            // WTS availability fences the assembly (which revokes the
            // overlay's confirmations itself); everything else is the
            // overlay's. The initial replay arrives before the assembly
            // exists and is applied by `install`.
            if case let .sessionAvailabilityChanged(available) = action {
                box.routeSessionAvailability(available)
            } else {
                cliOverlay.handleAction(action)
            }
        }
        host = uiHost
        box.install(WindowsSessionAssembly(
            uiHost: uiHost,
            includeConsoleHostsAsOwn: true,
            overlay: cliOverlay
        ))
    } else {
        box.assembly = WindowsSessionAssembly(
            uiHost: nil,
            includeConsoleHostsAsOwn: true,
            overlay: TerminalOverlay()
        )
    }
    await box.assembly?.start()
    await box.assembly?.submitText(task)
    // The active journal belongs to this real session; take only its aggregate
    // before tearing down the session, not a reference to its argument-bearing history.
    let summary: MinimalActionSummary?
    if flags.contains("--action-summary"), let assembly = box.assembly {
        summary = await assembly.journal.minimizedSummary()
    } else {
        summary = nil
    }
    await box.assembly?.stop()
    if let summary { print(summary.localText) }
    host?.stop()
    return 0
}

/// Moves the visible pointer guide to the target of point-based actions so
/// the user sees where the agent is about to act.
func pointerTravelIfPointTarget(_ action: Action, guide: WindowsPointerGuide?) async {
    guard let guide else { return }
    switch action {
    case let .click(target, _, _):
        if case let .point(point) = target { await guide.travel(to: point) }
    case let .moveMouse(to: point):
        await guide.travel(to: point)
    case let .drag(from, _):
        await guide.travel(to: from)
    default:
        break
    }
}

// MARK: - hardware / permissions / secrets / speak

func hardware(_ arguments: [String]) async throws -> Int {
    let info = await WindowsHardwareProfileProvider().current()
    let memoryGB = info.physicalMemoryBytes / 1_000_000_000
    let osVersion = "\(info.osVersion.major).\(info.osVersion.minor).\(info.osVersion.patch)"
    print("chip: \(info.chip)")
    print("architecture: \(info.architecture)")
    print("memory: \(memoryGB) GB")
    print("performance cores: \(info.performanceCores.map(String.init) ?? "unknown")")
    print("efficiency cores: \(info.efficiencyCores.map(String.init) ?? "n/a")")
    print("neural engine: \(info.hasNeuralEngine)")
    print("os: \(info.osName) \(osVersion)")
    return 0
}

func permissions(_ arguments: [String]) async throws -> Int {
    let provider = WindowsPermissionsProvider()
    for permission in Permission.allCases {
        let status = await provider.status(permission)
        print("\(permission.rawValue): \(status.rawValue)")
    }
    return 0
}

func secretsCommand(_ arguments: [String]) async throws -> Int {
    guard let action = arguments.first else {
        FileHandle.standardError.write(Data("usage: lumiere-win secrets <set|status|delete> <name> [value]\n".utf8))
        return 2
    }
    guard action == "set" || action == "status" || action == "delete" else {
        throw CLIError(description: "unknown secrets action: \(action) (expected set, status or delete)")
    }
    guard let name = arguments.dropFirst().first, !name.isEmpty else {
        throw CLIError(description: "secrets \(action) requires a secret name")
    }
    let store = WindowsCredentialStore()
    let ref = SecretRef(name: name)
    switch action {
    case "set":
        var value = arguments.count > 2 ? arguments[2] : nil
        if value == nil {
            FileHandle.standardError.write(Data("value for '\(name)' (input hidden): ".utf8))
            value = readLine()
        }
        guard let secret = value, !secret.isEmpty else {
            throw CLIError(description: "secrets set requires a non-empty value")
        }
        try await store.setSecret(Secret(secret), for: ref)
        print("stored \(name)")
    case "status":
        let secret = try await store.secret(for: ref)
        print(secret == nil ? "missing" : "present")
    default:
        try await store.removeSecret(for: ref)
        print("deleted \(name)")
    }
    return 0
}

func speak(_ arguments: [String]) async throws -> Int {
    var parts = arguments
    var locale = SpeechLanguage.currentLocale()
    if let index = parts.firstIndex(of: "--locale"), index + 1 < parts.count {
        locale = parts[index + 1]
        parts.removeSubrange(index...(index + 1))
    }
    let text = parts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else {
        throw CLIError(description: "speak requires text")
    }
    let provider = WindowsSapiTextToSpeechProvider()
    let output = WindowsAudioOutput()
    let stream = provider.synthesize(text, voice: nil, locale: locale)
    try await output.play(stream)
    return 0
}

// MARK: - Helpers

/// Forward reference so the overlay's stop callback (wired before the
/// assembly exists) can reach it; `@unchecked Sendable` like the assembly.
final class AssemblyBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: WindowsSessionAssembly?
    private var lastSessionAvailability: Bool?

    var assembly: WindowsSessionAssembly? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }

    /// Installs the assembly and applies any availability replayed before
    /// it existed, atomically against a concurrent lock/unlock callback:
    /// the callback and the install both fence under this lock, so a stale
    /// replay can never re-open a session that has since locked.
    func install(_ assembly: WindowsSessionAssembly) {
        lock.withLock {
            stored = assembly
            if lastSessionAvailability == true {
                assembly.sessionBecameAvailable()
            } else {
                // Refuse to start even if native registration or its reply timed out.
                assembly.sessionBecameUnavailable()
            }
        }
    }

    func routeSessionAvailability(_ available: Bool) {
        lock.withLock {
            lastSessionAvailability = available
            if available {
                stored?.sessionBecameAvailable()
            } else {
                stored?.sessionBecameUnavailable()
            }
        }
    }
}

/// Set by the Esc×2 watcher or the overlay stop button; polled between steps.
final class RunInterruptMonitor: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = false

    var triggered: Bool {
        lock.withLock { storage }
    }

    func trigger() {
        lock.withLock { storage = true }
    }
}

/// Terminal-backed `Overlay` for `run --runtime` without `--overlay`:
/// confirmations keep the classic y/N prompt, everything visual is a no-op.
final class TerminalOverlay: Overlay, @unchecked Sendable {
    func show(state: AgentState, detail: String?) async {
        let suffix = detail.map { ": \($0)" } ?? ""
        FileHandle.standardOutput.write(Data("\n[lumiere] \(state.rawValue)\(suffix)\n".utf8))
    }

    func highlight(_ rect: Rect, style: HighlightStyle) async {}

    func showPointerIntent(at point: Point) async {}

    func requestConfirmation(_ request: ConfirmationRequest) async -> Bool {
        FileHandle.standardOutput.write(Data("confirmation needed (\(request.risk)): \(request.summary)\n".utf8))
        _ = FlushConsoleInputBuffer(GetStdHandle(DWORD(bitPattern: Int32(-10))))
        FileHandle.standardOutput.write(Data("Execute? [y/N] ".utf8))
        let answer = (readLine() ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        let expired = Date() > request.expiresAt
        return !expired && ["y", "yes", "sim", "s"].contains(answer)
    }

    func hide() async {}
}
