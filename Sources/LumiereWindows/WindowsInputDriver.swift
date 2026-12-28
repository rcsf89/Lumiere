import Foundation
import WinSDK
import LumiereCore
import LumierePlatform
import CWinNative

/// Broadcast hub over the `CWinNative` low-level keyboard/mouse hooks.
///
/// The hooks start lazily on the first subscriber across either stream and
/// stop when the last subscriber terminates. The C callback context is an
/// unmanaged retained pointer to this box-free hub; callbacks only ever run
/// on the hook thread, which `lumiere_win_hooks_stop` joins before it
/// returns, so delivery after stop is impossible.
final class WindowsUserActivityHub: @unchecked Sendable {
    private let lock = NSLock()
    private var activityContinuations: [Foundation.UUID: AsyncStream<UserInputEvent>.Continuation] = [:]
    private var pointContinuations: [Foundation.UUID: AsyncStream<(UserInputEvent, Point?)>.Continuation] = [:]
    private var hookHandle: UnsafeMutableRawPointer?
    private var retainedSelf: UnsafeMutableRawPointer?
    private let agentTag: UInt

    init(agentTag: UInt) {
        self.agentTag = agentTag
    }

    deinit {
        stopHooks()
    }

    var userActivity: AsyncStream<UserInputEvent> {
        AsyncStream { continuation in
            let id = Foundation.UUID()
            continuation.onTermination = { [weak self] _ in
                self?.removeActivity(id)
            }
            var retainedToRelease: UnsafeMutableRawPointer?
            lock.withLock {
                activityContinuations[id] = continuation
                retainedToRelease = ensureHooksLocked()
            }
            if let retainedToRelease {
                Unmanaged<WindowsUserActivityHub>.fromOpaque(retainedToRelease).release()
            }
        }
    }

    var userActivityWithPoint: AsyncStream<(UserInputEvent, Point?)> {
        AsyncStream { continuation in
            let id = Foundation.UUID()
            continuation.onTermination = { [weak self] _ in
                self?.removePoint(id)
            }
            var retainedToRelease: UnsafeMutableRawPointer?
            lock.withLock {
                pointContinuations[id] = continuation
                retainedToRelease = ensureHooksLocked()
            }
            if let retainedToRelease {
                Unmanaged<WindowsUserActivityHub>.fromOpaque(retainedToRelease).release()
            }
        }
    }

    /// Starts the hooks if needed. Returns the `retainedSelf` pointer when
    /// hook installation failed so the caller can release it outside the
    /// lock (releasing inside could deadlock via `deinit -> stopHooks`).
    private func ensureHooksLocked() -> UnsafeMutableRawPointer? {
        guard hookHandle == nil else { return nil }
        if retainedSelf == nil {
            retainedSelf = Unmanaged.passRetained(self).toOpaque()
        }
        guard let handle = lumiere_win_hooks_start(agentTag, Self.hookCallback, retainedSelf) else {
            let retained = retainedSelf
            retainedSelf = nil
            return retained
        }
        hookHandle = handle
        return nil
    }

    private static let hookCallback: lumiere_win_input_callback = { kind, x, y, timestampMs, context in
        guard let context else { return }
        let hub = Unmanaged<WindowsUserActivityHub>.fromOpaque(context).takeUnretainedValue()
        hub.deliver(kind: Int(kind), x: x, y: y, timestampMs: timestampMs)
    }

    private func deliver(kind: Int, x: Double, y: Double, timestampMs: Int64) {
        let event: UserInputEvent
        switch kind {
        case 0:
            event = .escapePressed(Date(timeIntervalSince1970: Double(timestampMs) / 1000))
        case 1:
            event = .mouseMoved
        case 2:
            event = .mouseClicked
        case 3:
            event = .keyPressed
        default:
            return
        }
        // Click coordinates matter for overlay filtering; keyboard and
        // escape events carry no meaningful point.
        let point: Point? = (kind == 1 || kind == 2) ? Point(x: x, y: y) : nil
        // Copy under the lock, yield outside it: a slow subscriber must
        // never stall the hook thread.
        let (activities, points) = lock.withLock {
            (Array(activityContinuations.values), Array(pointContinuations.values))
        }
        for continuation in activities {
            continuation.yield(event)
        }
        for continuation in points {
            continuation.yield((event, point))
        }
    }

    private func removeActivity(_ id: Foundation.UUID) {
        let shouldStop = lock.withLock { () -> Bool in
            activityContinuations.removeValue(forKey: id)
            return hookHandle != nil && activityContinuations.isEmpty && pointContinuations.isEmpty
        }
        if shouldStop { stopHooks() }
    }

    private func removePoint(_ id: Foundation.UUID) {
        let shouldStop = lock.withLock { () -> Bool in
            pointContinuations.removeValue(forKey: id)
            return hookHandle != nil && activityContinuations.isEmpty && pointContinuations.isEmpty
        }
        if shouldStop { stopHooks() }
    }

    private func stopHooks() {
        let handle: UnsafeMutableRawPointer? = lock.withLock {
            let current = hookHandle
            hookHandle = nil
            return current
        }
        if let handle {
            lumiere_win_hooks_stop(handle)
        }
        let retained: UnsafeMutableRawPointer? = lock.withLock {
            let current = retainedSelf
            retainedSelf = nil
            return current
        }
        if let retained {
            Unmanaged<WindowsUserActivityHub>.fromOpaque(retained).release()
        }
    }
}

/// Input injection on Windows via `SendInput`.
///
/// Every injected `INPUT` carries `agentTag` in `dwExtraInfo`; the
/// `CWinNative` low-level hooks ignore events carrying that tag (and all
/// `SendInput`-marked events), so `userActivity` only reports the person's
/// input.
public final class WindowsInputDriver: InputDriver, @unchecked Sendable {
    /// Marker written into `dwExtraInfo` of every INPUT this driver sends.
    /// Application-specific synthetic-input marker; kept in sync with the native confirmation guard.
    public let agentTag: UInt

    private let hub: WindowsUserActivityHub
    private let hostPolicy: WindowsInputHostPolicy
    /// Runs before a volume key: the volume may be lowered while the person speaks.
    private let beforeVolumeKey: @Sendable () async -> Void
    /// Optional final boundary checked synchronously before any native input is
    /// issued (and again around host authorization inside `executeSync`): the
    /// assembly injects the session-availability fence here, throwing (e.g.
    /// `CancellationError`) while the Windows session is locked/disconnected, so
    /// input approved before the lock still never lands after it. Default: no
    /// boundary, today's behaviour. Deliberately not consulted by the drag/button
    /// release cleanup, which must always be able to let go.
    private let verifyBoundary: @Sendable () throws -> Void

    public init(agentTag: UInt = UInt(truncatingIfNeeded: 0x4C55_4D49_4552_4501),
                hostPolicy: WindowsInputHostPolicy = .requiresHost,
                beforeVolumeKey: @escaping @Sendable () async -> Void = {},
                verifyBoundary: @escaping @Sendable () throws -> Void = {}) {
        self.hostPolicy = hostPolicy
        self.beforeVolumeKey = beforeVolumeKey
        self.verifyBoundary = verifyBoundary
        self.agentTag = agentTag
        self.hub = WindowsUserActivityHub(agentTag: agentTag)
    }

    public var userActivity: AsyncStream<UserInputEvent> {
        hub.userActivity
    }

    public var userActivityWithPoint: AsyncStream<(UserInputEvent, Point?)> {
        hub.userActivityWithPoint
    }

    public func pointerSurroundings() async -> PointerSurroundings {
        var cursor = POINT()
        return PointerSurroundings(
            pointer: GetCursorPos(&cursor) ? Point(x: Double(cursor.x), y: Double(cursor.y)) : nil,
            screens: collectDisplays().map {
                Rect(x: Double($0.left), y: Double($0.top), width: Double($0.width), height: Double($0.height))
            })
    }

    public func execute(_ primitive: InputPrimitive) async throws {
        try verifyBoundary()
        try hostPolicy.authorize(pointer: false)
        try await Self.dispatchCancellable(primitive, beforeVolumeKey: beforeVolumeKey) { [agentTag, hostPolicy, verifyBoundary] operation in
            try Self.executeSync(operation, agentTag: agentTag, hostPolicy: hostPolicy, verify: {
                try verifyBoundary()
                try Task.checkCancellation()
            })
        }
    }

    /// Also used by synthetic tests without touching the actual Windows keyboard or mouse.
    static func dispatchCancellable(_ primitive: InputPrimitive, beforeVolumeKey: @Sendable () async -> Void,
                                    dispatch: @Sendable (InputPrimitive) throws -> Void) async throws {
        try Task.checkCancellation()
        if case let .press(combo) = primitive, combo.key.hasPrefix("volume-") { await beforeVolumeKey() }
        // The last await, including volume restoration, may have let Stop cancel the turn.
        try Task.checkCancellation()
        try dispatch(primitive)
    }

    /// Windows input is global: Escape or moving back after cancellation could act on someone
    /// else's window. The only permitted cleanup is release of the button already held by us.
    public func cancelDrag(button: MouseButton, origin: Point) async -> Bool {
        Self.finishCancelledDrag(button: button, release: releaseInjectedButton)
    }

    static func finishCancelledDrag(button: MouseButton, release: (MouseButton) throws -> Void) -> Bool {
        do {
            try release(button)
            return true
        } catch { return false }
    }

    /// Classic CLI final dispatch: after an async guide/approval, verify again directly before native input.
    /// The CLI does not use a volume-ducking callback. The desktop runtime retains its own audio lifecycle.
    public func executeChecked(_ primitive: InputPrimitive, verify: () throws -> Void) throws {
        try Self.executeSync(primitive, agentTag: agentTag, hostPolicy: hostPolicy, verify: { [verifyBoundary] in
            try verifyBoundary()
            try verify()
        })
    }

    /// Cleanup ONLY for a mouse-down sent by this driver. Do not move to a new window to release it.
    public func releaseInjectedButton(_ button: MouseButton) throws {
        try Self.send([Self.mouseInput(flags: Self.buttonFlags(button, isDown: false), agentTag: agentTag)])
    }

    static func executeSync(_ primitive: InputPrimitive, agentTag: UInt = 0,
                            hostPolicy: WindowsInputHostPolicy = .requiresHost, verify: () throws -> Void = {}) throws {
        func authorize(pointer: Bool, at point: Point? = nil) throws {
            try verify()
            try hostPolicy.authorize(pointer: pointer, at: point)
            try verify()
        }
        try verify()
        switch primitive {
        case let .moveMouse(to: point):
            try authorize(pointer: true, at: point)
            try move(to: point)
        case let .mouseDown(button, at: point):
            try authorize(pointer: true, at: point)
            try move(to: point)
            try authorize(pointer: true, at: point)
            try send([mouseInput(flags: buttonFlags(button, isDown: true), agentTag: agentTag)])
        case let .mouseUp(button, at: point):
            try authorize(pointer: true, at: point)
            try move(to: point)
            try authorize(pointer: true, at: point)
            try send([mouseInput(flags: buttonFlags(button, isDown: false), agentTag: agentTag)])
        case let .click(button, at: point, count):
            try authorize(pointer: true, at: point)
            try move(to: point)
            for _ in 0..<max(1, count) {
                try authorize(pointer: true, at: point)
                try send([
                    mouseInput(flags: buttonFlags(button, isDown: true), agentTag: agentTag),
                    mouseInput(flags: buttonFlags(button, isDown: false), agentTag: agentTag),
                ])
            }
        case let .scroll(at: point, dx, dy):
            guard dx.isFinite, dy.isFinite else { throw LumiereError.invalidInput("Non-finite scroll distance") }
            try authorize(pointer: true, at: point)
            try move(to: point)
            let vertical = wheelDeltas(dy)
            let horizontal = wheelDeltas(-dx)
            let inputs = vertical.map { mouseInput(flags: DWORD(MOUSEEVENTF_WHEEL), data: $0, agentTag: agentTag) }
                + horizontal.map { mouseInput(flags: DWORD(MOUSEEVENTF_HWHEEL), data: $0, agentTag: agentTag) }
            if !inputs.isEmpty { try authorize(pointer: true, at: point); try send(inputs) }
        case let .press(combo):
            guard !UnverifiedUndoPolicy.isShortcut(combo) else { throw InputDispatchRefusal.unverifiedUndo }
            if putsAway(combo) {
                try authorize(pointer: false)
                guard let foreground = foregroundWindow(), canMinimize(
                    evidence: ActionWindowContext.current,
                    foregroundPid: foreground.pid,
                    foregroundToken: handleValue(foreground.handle),
                    foregroundFrame: foreground.frame,
                    foregroundClass: windowClass(foreground.handle)
                ) else { throw InputDispatchRefusal.windowChanged }
                // Recheck the scoped foreground after host and cancellation verification.
                // Dispatch to that exact HWND, never send a window-manager key to
                // whichever application happens to receive the next event.
                try authorize(pointer: false)
                guard let current = foregroundWindow(), current.handle == foreground.handle,
                      current.isVisible, !IsIconic(current.handle),
                      GetAncestor(current.handle, UINT(GA_ROOT)) == current.handle,
                      canMinimize(
                        evidence: ActionWindowContext.current, foregroundPid: current.pid,
                        foregroundToken: handleValue(current.handle), foregroundFrame: current.frame,
                        foregroundClass: windowClass(current.handle)
                      ) else { throw InputDispatchRefusal.windowChanged }
                // Refuse the actual HWND owner as well as an app hosted in that window.
                var owner: DWORD = 0
                guard GetWindowThreadProcessId(current.handle, &owner) != 0,
                      owner != DWORD(GetCurrentProcessId()), GetForegroundWindow() == current.handle
                      else { throw InputDispatchRefusal.windowChanged }
                try verify()
                guard ShowWindowAsync(current.handle, SW_MINIMIZE) else {
                    throw LumiereError.system(operation: "input.minimizeWindow", code: lastWin32Error())
                }
                return
            }
            let keys = try pressInputs(combo, agentTag: agentTag)
            try authorize(pointer: false)
            let textBoundary = combo.modifiers.isEmpty && ["return", "enter", "tab"].contains(combo.key.lowercased())
            try send(keys, text: textBoundary)
        case let .typeText(text):
            let units = text.utf16.count
            guard units <= Int(UInt32.max) / 2 else { throw TextInsertionError.inputRefused }
            var inputs: [INPUT] = []
            inputs.reserveCapacity(units * 2)
            for unit in text.utf16 {
                inputs.append(unicodeInput(unit, keyUp: false, agentTag: agentTag))
                inputs.append(unicodeInput(unit, keyUp: true, agentTag: agentTag))
            }
            if !inputs.isEmpty { try authorize(pointer: false); try send(inputs, text: true) }
        }
    }

    /// Scroll distances are points, negative towards the end. A wheel notch (120) is about 100 points.
    /// Bound individual messages to signed 16-bit deltas, and reject non-finite planner values.
    static func wheelDeltas(_ points: Double) -> [Int32] {
        guard points.isFinite else { return [] }
        let limit = 32_767
        let total = Int(min(max(points * 1.2, -1_000_000), 1_000_000))
        guard total != 0 else { return [] }
        let full = Array(repeating: Int32(total.signum() * limit), count: abs(total) / limit)
        let remainder = Int32(total % limit)
        return remainder == 0 ? full : full + [remainder]
    }

    private static func move(to point: Point) throws {
        guard SetCursorPos(clampedInt32(point.x), clampedInt32(point.y)) else {
            throw LumiereError.system(operation: "SetCursorPos", code: lastWin32Error())
        }
    }

    /// Double-to-Int32 conversion that cannot trap on model-supplied values.
    private static func clampedInt32(_ value: Double) -> Int32 {
        guard value.isFinite else { return 0 }
        return Int32(min(max(value, -2_000_000_000), 2_000_000_000))
    }

    /// These are counts of INPUT events, not Swift characters or proof that a field kept the text.
    /// Never derive a suffix or emit synthetic recovery keys from a partial UTF-16 batch.
    static func checkTextDispatch(requested: Int, accepted: UInt32) throws {
        guard requested > 0 else { throw TextInsertionError.inputRefused }
        if accepted == 0 { throw TextInsertionError.inputRefused }
        guard UInt64(accepted) == UInt64(requested) else { throw TextInsertionError.effectUnconfirmed }
    }

    private static func send(_ inputs: [INPUT], text: Bool = false) throws {
        guard !inputs.isEmpty else { return }
        var inputs = inputs
        let count = inputs.count
        let sent = inputs.withUnsafeMutableBufferPointer { buffer in
            SendInput(UINT(count), buffer.baseAddress, Int32(MemoryLayout<INPUT>.size))
        }
        if text {
            try checkTextDispatch(requested: count, accepted: sent)
            return
        }
        guard sent == UINT(inputs.count) else {
            throw LumiereError.system(operation: "input.sendInput", code: lastWin32Error())
        }
    }

    private static func mouseInput(flags: DWORD, data: Int32 = 0, agentTag: UInt = 0) -> INPUT {
        var input = INPUT()
        input.type = DWORD(INPUT_MOUSE)
        input.mi.dwFlags = flags
        input.mi.mouseData = DWORD(bitPattern: data)
        input.mi.dwExtraInfo = ULONG_PTR(truncatingIfNeeded: agentTag)
        return input
    }

    private static func keyInput(virtualKey: WORD, flags: DWORD = 0, agentTag: UInt = 0) -> INPUT {
        var input = INPUT()
        input.type = DWORD(INPUT_KEYBOARD)
        input.ki.wVk = virtualKey
        input.ki.dwFlags = flags
        input.ki.dwExtraInfo = ULONG_PTR(truncatingIfNeeded: agentTag)
        return input
    }

    private static func unicodeInput(_ unit: UInt16, keyUp: Bool, agentTag: UInt = 0) -> INPUT {
        var input = INPUT()
        input.type = DWORD(INPUT_KEYBOARD)
        input.ki.wScan = WORD(unit)
        input.ki.dwFlags = DWORD(KEYEVENTF_UNICODE) | (keyUp ? DWORD(KEYEVENTF_KEYUP) : 0)
        input.ki.dwExtraInfo = ULONG_PTR(truncatingIfNeeded: agentTag)
        return input
    }

    private static func buttonFlags(_ button: MouseButton, isDown: Bool) -> DWORD {
        switch (button, isDown) {
        case (.left, true): return DWORD(MOUSEEVENTF_LEFTDOWN)
        case (.left, false): return DWORD(MOUSEEVENTF_LEFTUP)
        case (.right, true): return DWORD(MOUSEEVENTF_RIGHTDOWN)
        case (.right, false): return DWORD(MOUSEEVENTF_RIGHTUP)
        case (.middle, true): return DWORD(MOUSEEVENTF_MIDDLEDOWN)
        case (.middle, false): return DWORD(MOUSEEVENTF_MIDDLEUP)
        }
    }

    /// Cmd+M and Cmd+H can minimise the verified window only; there is no app-wide hide.
    /// Ctrl+M and Ctrl+H remain ordinary in-app commands.
    static func putsAway(_ combo: KeyCombo) -> Bool {
        combo.modifiers == [.command] && ["m", "h"].contains(combo.key)
    }

    /// The only window minimize may touch: the exact foreground window the verified-action
    /// scope authorized for this step. Without that evidence, or if pid/token/frame no longer
    /// match, refuse instead of minimizing whatever happens to be in front. The desktop and
    /// taskbar are never targets.
    static func canMinimize(evidence: ActionWindowEvidence?, foregroundPid: Int32,
                            foregroundToken: Int, foregroundFrame: Rect,
                            foregroundClass: String,
                            ownPid: Int32 = ProcessInfo.processInfo.processIdentifier) -> Bool {
        guard let evidence, foregroundPid > 0, foregroundToken != 0,
              foregroundFrame.size.width > 0, foregroundFrame.size.height > 0,
              !foregroundClass.isEmpty else { return false }
        return foregroundPid == evidence.identity.pid
            && foregroundPid != ownPid
            && foregroundToken == evidence.identity.token
            && foregroundFrame == evidence.identity.frame
            && !["Progman", "WorkerW", "Shell_TrayWnd", "Shell_SecondaryTrayWnd"].contains(foregroundClass)
    }

    /// Commands whose Mac chord is another one on Windows, not the same key with Ctrl. The rest of the app, the safety
    /// gate included, speaks the Mac's; only what is typed changes.
    static func windowsChord(for combo: KeyCombo) -> (key: String, modifiers: Set<Modifier>) {
        switch (combo.key, combo.modifiers) {
        case ("f", [.command, .control]): ("f11", [])
        case ("q", [.command]): ("f4", [.option])
        case ("up", [.command]): ("home", [.control])
        case ("down", [.command]): ("end", [.control])
        case ("left-bracket", [.command]): ("left", [.option])
        case ("right-bracket", [.command]): ("right", [.option])
        default: (combo.key, combo.modifiers)
        }
    }

    private static func pressInputs(_ combo: KeyCombo, agentTag: UInt) throws -> [INPUT] {
        let chord = windowsChord(for: combo)
        // With the desktop or the taskbar in front, Alt+F4 asks to shut the computer down.
        if chord.key == "f4", chord.modifiers.contains(.option),
           foregroundWindow().map({ ["Progman", "WorkerW", "Shell_TrayWnd"].contains(windowClass($0.handle)) }) ?? true {
            throw LumiereError.invalidInput("No application window in front to close")
        }
        var inputs: [INPUT] = []
        // Modifier press order: ctrl, alt, shift; release in reverse.
        // `.command` maps to Ctrl, never the Win key: canonical planner lines
        // say `press cmd+l` for "go to address bar", and Win+L locks the
        // workstation. `.option` is Alt; `.function` has no Windows key and
        // is dropped below.
        let modifierKeys: [(Modifier, WORD)] = [
            (.control, WORD(VK_CONTROL)),
            (.command, WORD(VK_CONTROL)),
            (.option, WORD(VK_MENU)),
            (.shift, WORD(VK_SHIFT)),
        ]
        var heldVirtualKeys: [WORD] = []
        for (modifier, virtualKey) in modifierKeys where chord.modifiers.contains(modifier) {
            if !heldVirtualKeys.contains(virtualKey) {
                heldVirtualKeys.append(virtualKey)
            }
        }
        for virtualKey in heldVirtualKeys {
            inputs.append(keyInput(virtualKey: virtualKey, agentTag: agentTag))
        }
        // .function has no Windows modifier key; it is dropped rather than
        // mapped to something unrelated.
        let (key, extended) = try virtualKey(for: chord.key)
        let flags = extended ? DWORD(KEYEVENTF_EXTENDEDKEY) : 0
        inputs.append(keyInput(virtualKey: key, flags: flags, agentTag: agentTag))
        inputs.append(keyInput(virtualKey: key, flags: flags | DWORD(KEYEVENTF_KEYUP), agentTag: agentTag))
        for virtualKey in heldVirtualKeys.reversed() {
            inputs.append(keyInput(virtualKey: virtualKey, flags: DWORD(KEYEVENTF_KEYUP), agentTag: agentTag))
        }
        return inputs
    }

    /// Internal (not private) so tests can exercise the key table.
    static func virtualKey(for canonicalKey: String) throws -> (WORD, Bool) {
        let named: [String: (UInt32, Bool)] = [
            "return": (0x0D, false), "escape": (0x1B, false), "tab": (0x09, false),
            "space": (0x20, false), "delete": (0x08, false), "forward-delete": (0x2E, true),
            "home": (0x24, true), "end": (0x23, true), "page-up": (0x21, true),
            "page-down": (0x22, true), "up": (0x26, true), "down": (0x28, true),
            "left": (0x25, true), "right": (0x27, true),
            "comma": (0xBC, false), "period": (0xBE, false), "slash": (0xBF, false),
            "backslash": (0xDC, false), "minus": (0xBD, false), "equal": (0xBB, false),
            "left-bracket": (0xDB, false), "right-bracket": (0xDD, false),
            "semicolon": (0xBA, false), "quote": (0xDE, false), "grave": (0xC0, false),
            "media-play-pause": (0xB3, true), "media-next": (0xB0, true), "media-previous": (0xB1, true),
            "volume-up": (0xAF, true), "volume-down": (0xAE, true), "volume-mute": (0xAD, true),
        ]
        if let entry = named[canonicalKey] {
            return (WORD(entry.0), entry.1)
        }
        if let rangeIndex = canonicalKey.firstIndex(where: { _ in true }), canonicalKey.count == 1 {
            let character = canonicalKey[rangeIndex]
            if character.isLetter, let ascii = character.asciiValue {
                return (WORD(ascii & 0xDF), false) // VK_A...VK_Z layout-independent
            }
            if character.isNumber, let ascii = character.asciiValue {
                return (WORD(ascii), false) // VK_0...VK_9
            }
        }
        if canonicalKey.hasPrefix("f"), let number = Int(canonicalKey.dropFirst()), (1...24).contains(number) {
            return (WORD(0x6F + number), false) // VK_F1...VK_F24
        }
        // No fallback: every canonical key is listed above, so an unmapped
        // key (e.g. f13 before this table covered it) must fail loudly
        // instead of silently injecting some other character.
        throw LumiereError.invalidInput("No Windows virtual key for canonical key: \(canonicalKey)")
    }
}
