import Foundation
import Testing
import LumiereCore
import LumierePlatform
import LumiereRuntime
@testable import LumiereWindows

@Suite("Windows UIA navigation adapters, action summary and media policy")
struct WindowsUIANavigationAdaptersTests {

    @Test func routingOnlyMenuPortCannotBorrowAnUnrelatedActionWindow() async {
        let app = AppRef(bundleID: "test.fixture", name: "Fixture", pid: 42)
        let identity = WindowCaptureIdentity(pid: app.pid, token: 71,
            frame: Rect(x: 0, y: 0, width: 200, height: 100))
        let inherited = ActionWindowEvidence(identity: identity, rootElement: ElementID(rawValue: "existing-root"))
        // This closure must never even be consulted: an active boundary is
        // not permission for the routing layer to search for a native command.
        let port = WindowsMenuCommand(isActive: { preconditionFailure("unexpected native admission") })
        let result = await ActionWindowContext.$current.withValue(inherited) {
            await port.pressMenuItem(titledAnyOf: ["Full screen"], in: app, timeout: .milliseconds(300))
        }
        #expect(result == .blockedBeforeCommand)
    }

    // MARK: - Test Doubles

    private struct FakeMenuItem: Equatable, Sendable {
        var id: String
        var title: String
        var enabled: Bool = true
        var blocked: Bool = false
        var canExpand: Bool = false
    }

    private final class FakeCommandMenuBar: WindowsCommandMenuBar, @unchecked Sendable {
        typealias Element = FakeMenuItem

        private let lock = NSLock()
        var authorized: Bool = true
        var window: WindowsWindowObservation?
        var menus: [FakeMenuItem]
        var itemsByMenu: [String: [FakeMenuItem]]
        var closedMenus: Set<String>
        var pressAnswer: WindowsMenuCommand.PressAnswer = .done
        var onExpand: (@Sendable (FakeCommandMenuBar, String) -> Void)?

        private(set) var expandedMenus: [String] = []
        private(set) var collapsedMenus: [String] = []
        private(set) var currentlyOpenMenus: Set<String> = []
        private(set) var pressedItems: [String] = []

        init(
            window: WindowsWindowObservation?,
            menus: [FakeMenuItem],
            itemsByMenu: [String: [FakeMenuItem]],
            closedMenus: Set<String> = []
        ) {
            self.window = window
            self.menus = menus
            self.itemsByMenu = itemsByMenu
            self.closedMenus = closedMenus
        }

        func isAuthorized() -> Bool { lock.withLock { authorized } }
        func verifyForegroundWindow() -> WindowsWindowObservation? { lock.withLock { window } }
        func topMenus(in window: WindowsWindowObservation) async -> [FakeMenuItem]? { lock.withLock { menus } }

        func directItems(of topMenu: FakeMenuItem, in window: WindowsWindowObservation) async -> [FakeMenuItem]? {
            lock.withLock {
                if closedMenus.contains(topMenu.id) && !currentlyOpenMenus.contains(topMenu.id) {
                    return []
                }
                return itemsByMenu[topMenu.id] ?? []
            }
        }

        func canExpand(_ topMenu: FakeMenuItem) -> Bool { topMenu.canExpand }

        func setExpansion(_ expanded: Bool, of menu: FakeMenuItem, in window: WindowsWindowObservation,
                          requiring prior: BoundMenuExpansionState?) async -> BoundMenuExpansionOutcome {
            let before = lock.withLock { BoundMenuExpansionState(expanded: currentlyOpenMenus.contains(menu.id), generation: 11, rootGeneration: 12) }
            guard prior == nil || prior == before else { return .notSent }
            if before.expanded == expanded { return .already(before) }
            let callback = lock.withLock { () -> (@Sendable (FakeCommandMenuBar, String) -> Void)? in
                if expanded {
                    expandedMenus.append(menu.id); currentlyOpenMenus.insert(menu.id); return onExpand
                }
                collapsedMenus.append(menu.id); currentlyOpenMenus.remove(menu.id); return nil
            }
            callback?(self, menu.id)
            return .changed(.init(expanded: expanded, generation: 11, rootGeneration: 12))
        }

        func binding(of item: FakeMenuItem, under menu: FakeMenuItem, in window: WindowsWindowObservation) async -> WindowsMenuChildBinding? {
            WindowsMenuChildBinding(item: 10, parent: 11, root: 12)
        }

        func sameApprovedItem(_ approved: FakeMenuItem, _ live: FakeMenuItem) -> Bool { approved == live }

        func title(of item: FakeMenuItem) -> String? { item.title }
        func isEnabled(_ item: FakeMenuItem) -> Bool { item.enabled }
        func isBlockedControl(_ item: FakeMenuItem) -> Bool { item.blocked }

        func press(_ item: FakeMenuItem, under menu: FakeMenuItem, in window: WindowsWindowObservation,
                   bound: WindowsMenuChildBinding) async -> WindowsMenuCommand.PressAnswer {
            lock.withLock {
                pressedItems.append(item.id)
                return pressAnswer
            }
        }

        func snapshotState() -> (expanded: [String], collapsed: [String], open: Set<String>, pressed: [String]) {
            lock.withLock { (expandedMenus, collapsedMenus, currentlyOpenMenus, pressedItems) }
        }
    }

    private final class FakeTabSearchBackend: WindowsTabSearchBackend, @unchecked Sendable {
        private let lock = NSLock()
        var ownPIDs: Set<Int32> = [999]
        var foregroundWindow: WindowsWindowObservation?
        var title: String? = "Página Inicial - Google Chrome"
        var focused: TabSearchFocus?
        var rowTitles: [String]? = ["Gmail - Caixa de entrada", "YouTube"]
        var authorizeThrows: Error?
        private(set) var sentPrimitives: [InputPrimitive] = []

        func isOwnProcess(_ pid: Int32) -> Bool { lock.withLock { ownPIDs.contains(pid) } }

        func foregroundWindowObservation(for pid: Int32) -> WindowsWindowObservation? {
            lock.withLock {
                guard let fg = foregroundWindow, fg.pid == pid else { return nil }
                return fg
            }
        }

        func windowTitle(of window: WindowsWindowObservation) -> String? {
            lock.withLock { foregroundWindow == window ? title : nil }
        }

        func focusedElement(in app: AppRef, window: WindowsWindowObservation) async -> TabSearchFocus? {
            lock.withLock { foregroundWindow == window ? focused : nil }
        }

        func rows(listedWith field: TabSearchFocus, in app: AppRef, window: WindowsWindowObservation) async -> [String]? {
            lock.withLock { foregroundWindow == window ? rowTitles : nil }
        }

        func authorizeInput() throws {
            if let error = lock.withLock({ authorizeThrows }) { throw error }
        }

        func send(_ primitive: InputPrimitive) async throws {
            lock.withLock { sentPrimitives.append(primitive) }
        }

        func setForeground(_ obs: WindowsWindowObservation?) {
            lock.withLock { foregroundWindow = obs }
        }

        func recordedPrimitives() -> [InputPrimitive] {
            lock.withLock { sentPrimitives }
        }
    }

    private struct FakeProbeElement: Equatable, Sendable {
        var id: String
        var title: String?
        var accel: String?
    }

    private final class FakeNewItemMenuSource: WindowsNewItemMenuSource, @unchecked Sendable {
        typealias Element = FakeProbeElement

        private let lock = NSLock()
        var window: WindowsWindowObservation?
        var menus: [FakeProbeElement]
        var itemsByMenu: [String: [FakeProbeElement]]
        var onReadMenu: (@Sendable (FakeNewItemMenuSource, String) -> Void)?

        init(window: WindowsWindowObservation?, menus: [FakeProbeElement], itemsByMenu: [String: [FakeProbeElement]]) {
            self.window = window
            self.menus = menus
            self.itemsByMenu = itemsByMenu
        }

        func verifyForegroundWindow() -> WindowsWindowObservation? { lock.withLock { window } }
        func topMenus(in window: WindowsWindowObservation) async -> [FakeProbeElement]? { lock.withLock { menus } }
        func title(of topMenu: FakeProbeElement) -> String? { topMenu.title }

        func directItems(of topMenu: FakeProbeElement, in window: WindowsWindowObservation) async -> [FakeProbeElement]? {
            let callback = lock.withLock { onReadMenu }
            callback?(self, topMenu.id)
            return lock.withLock { itemsByMenu[topMenu.id] }
        }

        func facts(of item: FakeProbeElement) -> WindowsNewItemMenuProbe.MenuItemFacts? {
            WindowsNewItemMenuProbe.MenuItemFacts(title: item.title, acceleratorText: item.accel)
        }

        func setWindow(_ obs: WindowsWindowObservation?) {
            lock.withLock { window = obs }
        }
    }

    private let verifiedWindow = WindowsWindowObservation(
        pid: 4200,
        token: 0x1001,
        frame: Rect(x: 0, y: 0, width: 1280, height: 800)
    )

    // MARK: - 1. Closed-Menu Command Search (WindowsMenuCommand)

    @Test func closedMenuSearchExpandsMatchesAndPressesUniqueItem() async {
        let bar = FakeCommandMenuBar(
            window: verifiedWindow,
            menus: [
                FakeMenuItem(id: "file", title: "Ficheiro", canExpand: true),
                FakeMenuItem(id: "view", title: "Ver", canExpand: true),
            ],
            itemsByMenu: [
                "file": [FakeMenuItem(id: "new", title: "Novo")],
                "view": [
                    FakeMenuItem(id: "zoom", title: "Ampliar"),
                    FakeMenuItem(id: "fs", title: "Entrar em Ecrã Inteiro"),
                ],
            ],
            closedMenus: ["file", "view"]
        )

        let outcome = await WindowsMenuCommand.press(
            titles: ["Entrar em Ecra Inteiro", "Enter Full Screen"],
            in: bar,
            isCancelled: { false },
            isPastDeadline: { false }
        )

        #expect(outcome.result == .pressed)
        #expect(outcome.reason == .pressed)
        #expect(outcome.matchedCount == 1)
        let state = bar.snapshotState()
        #expect(state.pressed == ["fs"])
        #expect(state.collapsed.contains("file"))
    }

    @Test func closedMenuSearchRefusesAmbiguousMatchesAndCollapsesMenu() async {
        let bar = FakeCommandMenuBar(
            window: verifiedWindow,
            menus: [
                FakeMenuItem(id: "view", title: "Ver", canExpand: true),
                FakeMenuItem(id: "window", title: "Janela", canExpand: true),
            ],
            itemsByMenu: [
                "view": [FakeMenuItem(id: "fs-1", title: "Ecrã Inteiro")],
                "window": [FakeMenuItem(id: "fs-2", title: "Ecrã Inteiro")],
            ],
            closedMenus: ["view", "window"]
        )

        let outcome = await WindowsMenuCommand.press(
            titles: ["Ecrã Inteiro"],
            in: bar,
            isCancelled: { false },
            isPastDeadline: { false }
        )

        #expect(outcome.result == .blockedBeforeCommand)
        #expect(outcome.reason == .ambiguous)
        #expect(outcome.matchedCount == 2)
        let state = bar.snapshotState()
        #expect(state.pressed.isEmpty)
        #expect(state.open.isEmpty)
    }

    @Test func closedMenuSearchNeverCleansUpAfterFocusLoss() async {
        let otherWindow = WindowsWindowObservation(
            pid: 4200,
            token: 0x2002,
            frame: Rect(x: 40, y: 40, width: 800, height: 600)
        )
        let bar = FakeCommandMenuBar(
            window: verifiedWindow,
            menus: [FakeMenuItem(id: "view", title: "Ver", canExpand: true)],
            itemsByMenu: ["view": [FakeMenuItem(id: "fs", title: "Ecrã Inteiro")]],
            closedMenus: ["view"]
        )
        bar.onExpand = { target, _ in
            target.window = otherWindow
        }

        let outcome = await WindowsMenuCommand.press(
            titles: ["Ecrã Inteiro"],
            in: bar,
            isCancelled: { false },
            isPastDeadline: { false }
        )

        #expect(outcome.result == .blockedBeforeCommand) // no fallback on the new window
        #expect(outcome.reason == .focusLost)
        let state = bar.snapshotState()
        #expect(state.pressed.isEmpty)
        #expect(state.open == ["view"])
        #expect(state.collapsed.isEmpty) // do not touch the previous or replacement window
    }

    @Test func closedMenuSearchRefusesOnCancellationAndUnauthorized() async {
        let bar = FakeCommandMenuBar(
            window: verifiedWindow,
            menus: [FakeMenuItem(id: "view", title: "Ver", canExpand: true)],
            itemsByMenu: ["view": [FakeMenuItem(id: "fs", title: "Ecrã Inteiro")]],
            closedMenus: ["view"]
        )

        let cancelled = await WindowsMenuCommand.press(
            titles: ["Ecrã Inteiro"],
            in: bar,
            isCancelled: { true },
            isPastDeadline: { false }
        )
        #expect(cancelled.result == .blockedBeforeCommand)
        #expect(cancelled.reason == .cancelled)
        #expect(bar.snapshotState().pressed.isEmpty)

        bar.authorized = false
        let unauthorized = await WindowsMenuCommand.press(
            titles: ["Ecrã Inteiro"],
            in: bar,
            isCancelled: { false },
            isPastDeadline: { false }
        )
        #expect(unauthorized.result == .blockedBeforeCommand)
        #expect(unauthorized.reason == .unauthorized)
        #expect(bar.snapshotState().expanded.isEmpty)
    }

    // MARK: - 2. Chromium Tab Search Surface (WindowsTabSearchSurface)

    @Test func chromiumTabSearchMatchesVerifiedBrowserAndDispatchesInput() async throws {
        let backend = FakeTabSearchBackend()
        let chrome = AppRef(
            bundleID: "c:\\program files\\google\\chrome\\application\\chrome.exe",
            name: "Google Chrome",
            pid: verifiedWindow.pid
        )
        let searchField = TabSearchFocus(id: "42,100", rawRole: "AXTextField", names: ["Pesquisar separadores"], isInPage: false)
        backend.foregroundWindow = verifiedWindow
        backend.focused = searchField
        backend.rowTitles = ["Gmail - Caixa de entrada", "YouTube"]

        let surface = WindowsTabSearchSurface(backend: backend, isActive: { true })

        #expect(await surface.isInFront(chrome))
        #expect(await surface.focus(in: chrome) == searchField)
        #expect(await surface.rows(listedWith: searchField, in: chrome) == ["Gmail - Caixa de entrada", "YouTube"])
        #expect(await surface.windowTitle(of: chrome) == "Página Inicial - Google Chrome")

        try await surface.send(.typeText("gmail"))
        #expect(backend.recordedPrimitives().count == 1)
    }

    @Test func chromiumTabSearchRefusesScopeMismatchAndNonBrowser() async {
        let backend = FakeTabSearchBackend()
        let chrome = AppRef(
            bundleID: "c:\\program files\\google\\chrome\\application\\chrome.exe",
            name: "Google Chrome",
            pid: verifiedWindow.pid
        )
        let notepad = AppRef(
            bundleID: "c:\\windows\\system32\\notepad.exe",
            name: "Notepad",
            pid: verifiedWindow.pid
        )
        let searchField = TabSearchFocus(id: "42,100", rawRole: "AXTextField", names: ["Search Tabs"], isInPage: false)
        backend.foregroundWindow = verifiedWindow
        backend.focused = searchField

        let surface = WindowsTabSearchSurface(backend: backend, isActive: { true })

        // Non-browser is refused immediately.
        #expect(await surface.isInFront(notepad) == false)
        #expect(await surface.focus(in: notepad) == nil)

        // Pin scope to verifiedWindow.
        #expect(await surface.isInFront(chrome))

        // Window token changes: scope mismatch must refuse reads and input.
        let differentWindow = WindowsWindowObservation(
            pid: verifiedWindow.pid,
            token: 0x9999,
            frame: verifiedWindow.frame
        )
        backend.setForeground(differentWindow)

        #expect(await surface.isInFront(chrome) == false)
        #expect(await surface.focus(in: chrome) == nil)
        #expect(await surface.rows(listedWith: searchField, in: chrome) == nil)
        await #expect(throws: InputDispatchRefusal.windowChanged) {
            try await surface.send(.typeText("youtube"))
        }
        #expect(backend.recordedPrimitives().isEmpty)
    }

    @Test func chromiumTabSearchRefusesWhenCancelledOrBoundaryRevoked() async {
        let backend = FakeTabSearchBackend()
        let chrome = AppRef(
            bundleID: "c:\\program files\\google\\chrome\\application\\chrome.exe",
            name: "Google Chrome",
            pid: verifiedWindow.pid
        )
        backend.foregroundWindow = verifiedWindow
        let searchField = TabSearchFocus(id: "42,100", rawRole: "AXTextField", names: ["Search Tabs"], isInPage: false)
        backend.focused = searchField

        let boundary = WindowsSessionBoundary(generation: 1)
        #expect(boundary.activate(vision: false))
        let surface = WindowsTabSearchSurface(backend: backend, isActive: { boundary.isActive })

        // Establish pinned scope while active.
        #expect(await surface.isInFront(chrome))

        // Revoke boundary -> all reads fail closed and send throws CancellationError.
        boundary.revoke()
        #expect(await surface.isInFront(chrome) == false)
        #expect(await surface.focus(in: chrome) == nil)
        #expect(await surface.rows(listedWith: searchField, in: chrome) == nil)
        await #expect(throws: CancellationError.self) {
            try await surface.send(.typeText("docs"))
        }
        #expect(backend.recordedPrimitives().isEmpty)
    }

    @Test func chromiumTabSearchWebAreaAndRowExtractionDistinguishesChromeUI() {
        let chromeWebUI = ScreenElement(
            id: ElementID(rawValue: "webui"),
            role: .group,
            rawRole: "AXWebArea",
            value: "chrome://tab-search.top-chrome/",
            isEnabled: true,
            isFocused: false,
            isSelected: false,
            actions: [],
            depth: 1
        )
        let field = ScreenElement(
            id: ElementID(rawValue: "field"),
            role: .textField,
            rawRole: "AXTextField",
            title: "Pesquisar separadores",
            isEnabled: true,
            isFocused: true,
            isSelected: false,
            actions: [],
            parent: chromeWebUI.id,
            depth: 2
        )
        let row1 = ScreenElement(
            id: ElementID(rawValue: "row1"),
            role: .staticText,
            rawRole: "AXStaticText",
            title: "Lumière — GitHub",
            isEnabled: true,
            isFocused: false,
            isSelected: false,
            actions: [],
            parent: chromeWebUI.id,
            depth: 2
        )
        let secretRow = ScreenElement(
            id: ElementID(rawValue: "secret"),
            role: .textField,
            rawRole: "AXTextField",
            subrole: "AXSecureTextField",
            title: "PasswordField",
            isEnabled: true,
            isFocused: false,
            isSelected: false,
            actions: [],
            parent: chromeWebUI.id,
            depth: 2
        )
        let snapshot = AccessibilitySnapshot(
            app: AppRef(bundleID: "c:\\chrome.exe", name: "Chrome", pid: 4200),
            windowTitle: "Chrome",
            elements: [chromeWebUI, field, row1, secretRow],
            capturedAt: .now,
            focusedElement: field.id
        )
        let byID = Dictionary(uniqueKeysWithValues: snapshot.elements.map { ($0.id, $0) })
        #expect(WindowsTabSearchSurface.isElementInWebPage(field, elementsByID: byID) == false)

        let focus = TabSearchFocus(id: field.id.rawValue, rawRole: field.rawRole, names: ["Pesquisar separadores"], isInPage: false)
        #expect(WindowsTabSearchSurface.extractRows(listedWith: focus, from: snapshot) == ["Lumière — GitHub"])
    }

    // MARK: - 3. New-Item Menu Probe (WindowsNewItemMenuProbe)

    @Test func newItemMenuProbeDiscoversCtrlNAndIgnoresCtrlShiftN() async {
        let source = FakeNewItemMenuSource(
            window: verifiedWindow,
            menus: [
                FakeProbeElement(id: "edit", title: "Editar", accel: nil),
                FakeProbeElement(id: "file", title: "Ficheiro", accel: nil),
            ],
            itemsByMenu: [
                "edit": [FakeProbeElement(id: "copy", title: "Copiar", accel: "Ctrl+C")],
                "file": [
                    FakeProbeElement(id: "new-incognito", title: "Nova janela privada", accel: "Ctrl+Shift+N"),
                    FakeProbeElement(id: "new-doc", title: "Novo documento\tCtrl+N", accel: nil),
                ],
            ]
        )

        let outcome = await WindowsNewItemMenuProbe.probe(
            in: source,
            isCancelled: { false },
            isPastDeadline: { false }
        )

        #expect(outcome.result == .found)
        #expect(outcome.title == "Novo documento")
        // Prioritized "Ficheiro" first so only 1 menu was read.
        #expect(outcome.menusRead == 1)
    }

    @Test func newItemMenuProbeRefusesOutOfScopeWindowAndCancellation() async {
        let outOfScope = FakeNewItemMenuSource(
            window: nil,
            menus: [FakeProbeElement(id: "file", title: "File", accel: nil)],
            itemsByMenu: ["file": [FakeProbeElement(id: "new", title: "New Tab", accel: "Ctrl+N")]]
        )
        let refused = await WindowsNewItemMenuProbe.probe(
            in: outOfScope,
            isCancelled: { false },
            isPastDeadline: { false }
        )
        #expect(refused.result == .scopeMismatch)
        #expect(refused.title == nil)

        let inScope = FakeNewItemMenuSource(
            window: verifiedWindow,
            menus: [FakeProbeElement(id: "file", title: "File", accel: nil)],
            itemsByMenu: ["file": [FakeProbeElement(id: "new", title: "New Tab", accel: "Ctrl+N")]]
        )
        let cancelled = await WindowsNewItemMenuProbe.probe(
            in: inScope,
            isCancelled: { true },
            isPastDeadline: { false }
        )
        #expect(cancelled.result == .cancelled)
        #expect(cancelled.title == nil)
    }

    // MARK: - 4. Local Action Summary Redaction & Explicit Media Player Policy

    @Test func localActionSummaryAggregatesWithoutLeakingSensitivePayloads() throws {
        var builder = WindowsLocalActionSummaryBuilder(sessionGeneration: 7)
        let secretText = "PalavraPasseSuperSecreta98765"
        let secretURL = try #require(URL(string: "https://banco.privado.example/conta?token=xyz999"))

        builder.record(action: .typeText(text: secretText, into: nil), outcome: .success, effectApplied: true)
        builder.record(action: .openURL(secretURL), outcome: .success, effectApplied: nil)
        builder.record(action: .press(try KeyCombo(key: "f11", modifiers: [])), outcome: .skipped(reason: "fora de âmbito"), effectApplied: false)
        builder.recordUndone()

        let summary = builder.build()
        #expect(summary.sessionGeneration == 7)
        #expect(summary.totalActions == 3)
        #expect(summary.countsByKind[.text] == 1)
        #expect(summary.countsByKind[.navigation] == 1)
        #expect(summary.countsByKind[.keyboard] == 1)
        #expect(summary.countsByResult[.reportedSuccess] == 2)
        #expect(summary.countsByResult[.skippedOrRefused] == 1)
        #expect(summary.reportedEffects == 1)
        #expect(summary.unverifiedEffects == 1)
        #expect(summary.undoneCount == 1)

        let rendered = summary.localText
        #expect(!rendered.contains(secretText))
        #expect(!rendered.contains("banco.privado.example"))
        #expect(!rendered.contains("xyz999"))
        #expect(rendered.contains("sessão #7"))
    }

    @Test func mediaPlayerSelectionRefusesBlindHijackingAndRespectsExplicitChoice() {
        let spotify = WindowsAudioSessionCandidate(
            pid: 101,
            executablePath: "C:\\Users\\Rui\\AppData\\Roaming\\Spotify\\Spotify.exe",
            displayName: "Spotify",
            isPlaying: true
        )
        let vlc = WindowsAudioSessionCandidate(
            pid: 102,
            executablePath: "C:\\Program Files\\VideoLAN\\VLC\\vlc.exe",
            displayName: "VLC",
            isPlaying: true
        )
        let teams = WindowsAudioSessionCandidate(
            pid: 103,
            executablePath: "C:\\Apps\\ms-teams.exe",
            displayName: "Microsoft Teams",
            isPlaying: true,
            isCapturingMicrophone: true
        )
        let own = WindowsAudioSessionCandidate(
            pid: 104,
            executablePath: "C:\\Lumiere\\LumiereWinApp.exe",
            displayName: "Lumière",
            isPlaying: true,
            isOwnProcess: true
        )

        // Single active eligible player -> selected.
        #expect(WindowsMediaPlayerSelectionPolicy.select(from: [spotify, own]) == .selected(spotify))

        // Two active eligible players without explicit choice -> ambiguous (no blind hijacking).
        #expect(WindowsMediaPlayerSelectionPolicy.select(from: [spotify, vlc]) == .ambiguous([spotify, vlc]))

        // Explicit player name resolves ambiguity cleanly.
        #expect(WindowsMediaPlayerSelectionPolicy.select(from: [spotify, vlc], explicitPlayerName: "VLC") == .selected(vlc))

        // Call app / mic-capturing process is blocked.
        #expect(WindowsMediaPlayerSelectionPolicy.select(from: [teams]) == .blockedNonMedia(pid: teams.pid))
        #expect(WindowsMediaPlayerSelectionPolicy.select(from: [teams, spotify], explicitPlayerName: "Microsoft Teams") == .blockedNonMedia(pid: teams.pid))

        // Own process alone -> none eligible.
        #expect(WindowsMediaPlayerSelectionPolicy.select(from: [own]) == .noneEligible)
    }

    @Test func windowMonitorSelectionAndSessionRecoveryAlignWithBoundaryAndCaptureGate() throws {
        let primary = DisplayMonitors(id: DisplayID(rawValue: 10), left: 0, top: 0, width: 1920, height: 1080, isPrimary: true)
        let secondary = DisplayMonitors(id: DisplayID(rawValue: 20), left: 1920, top: 0, width: 1920, height: 1080, isPrimary: false)

        let selectedMonitor = try WindowsWindowAndMonitorSelector.selectMonitor(requested: primary.id, in: [primary, secondary])
        #expect(selectedMonitor == primary)

        let selectedWindow = try WindowsWindowAndMonitorSelector.selectWindow(
            candidates: [verifiedWindow],
            pinned: verifiedWindow.token,
            requiredPID: verifiedWindow.pid,
            excluding: [999],
            on: primary
        )
        #expect(selectedWindow == verifiedWindow)

        // Window outside secondary monitor is rejected.
        #expect(throws: LumiereError.self) {
            _ = try WindowsWindowAndMonitorSelector.selectWindow(
                candidates: [verifiedWindow],
                pinned: verifiedWindow.token,
                requiredPID: verifiedWindow.pid,
                excluding: [999],
                on: secondary
            )
        }

        // Session recovery tracks boundary + capture gate + window + display.
        let boundary = WindowsSessionBoundary(generation: 12)
        #expect(boundary.activate(vision: true))

        #expect(
            WindowsSessionRecoveryPolicy.evaluate(
                boundary: boundary,
                expectedWindow: verifiedWindow,
                currentWindow: verifiedWindow,
                requestedDisplay: primary.id,
                monitors: [primary, secondary],
                requiresCapture: true
            ) == .continueSession(generation: 12)
        )

        #expect(
            WindowsSessionRecoveryPolicy.evaluate(
                boundary: boundary,
                expectedWindow: verifiedWindow,
                currentWindow: verifiedWindow,
                requestedDisplay: DisplayID(rawValue: 99),
                monitors: [primary, secondary],
                requiresCapture: true
            ) == .halted(reason: .displayDisconnected)
        )

        boundary.revoke()
        #expect(
            WindowsSessionRecoveryPolicy.evaluate(
                boundary: boundary,
                expectedWindow: verifiedWindow,
                currentWindow: verifiedWindow,
                requestedDisplay: primary.id,
                monitors: [primary, secondary],
                requiresCapture: true
            ) == .rebuildRequired(reason: .boundaryRevoked)
        )
    }
}
