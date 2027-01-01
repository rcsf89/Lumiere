import Foundation
import Testing
import LumiereCore
import LumierePlatform
@testable import LumiereRuntime
import LumiereTestSupport

private let browser = AppRef(bundleID: "com.ardia.browser", name: "Browser", pid: 42)
private let files = AppRef(bundleID: "com.apple.finder", name: "Files", pid: 43)

/// A browser that shows no tab strip and has a tab search: the menu item opens a field with the focus, the list
/// below it narrows a while after typing, arrows move, Return goes, Escape closes. Its time only passes when the
/// search sleeps: nothing here waits for a clock.
private final class SearchBrowser: TabSearchSurface, MenuCommandPressing, @unchecked Sendable {
    enum Menu {
        case opens, missing, silent, stealsFocus
        case uncertainWithCoincidentField(MenuCommandOutcome)
    }

    struct State {
        var tabs: [String]
        var current = 0
        var menu = Menu.opens
        var isOpen = false
        var query = ""
        var filtered: [String] = []
        var listed: [String] = []
        var narrowsAt = Duration.zero
        var selected = 0
        var now = Duration.zero
        var inFront = true
        /// Where the focus is when the search is not open.
        var focus = TabSearchFocus(id: "page", rawRole: "AXWebArea", names: [])
        var presses = 0
        var sent: [String] = []
        var focusWhileOpen: TabSearchFocus?
        var openedFocusReads = 0
        var rowsReads = 0
        var frontReads = 0
        var titleReads = 0
        /// How long the tab gone to takes to name the window, as a sleeping one does.
        var titleAfter = Duration.zero
        var returnedAt: Duration?
        /// Another application comes forward with Return.
        var leavesOnReturn = false
        /// Return leaves the window as it was.
        var returnDoesNothing = false
        var reorderAfterDown = false
        var loseFocusOnSelectAll = false
        var returnedTitle: String?
        var unknownFocusAfterReturn = false
        var titleReadDelayAfterReturn = Duration.zero
        /// The app lists nothing it can be read from.
        var listsNothing = false
        var onSleep: (@Sendable (inout State) -> Void)?
    }

    private let lock = NSLock()
    private var state: State

    init(_ tabs: [String], change: (inout State) -> Void = { _ in }) {
        var state = State(tabs: tabs)
        change(&state)
        self.state = state
    }

    func with<Value>(_ body: (inout State) -> Value) -> Value { lock.withLock { body(&state) } }

    var sent: [String] { with { $0.sent } }
    var presses: Int { with { $0.presses } }
    var isOpen: Bool { with { $0.isOpen } }
    var title: String { with { $0.tabs[$0.current] } }

    var clock: RouterClock {
        RouterClock(
            now: { self.with { $0.now } },
            sleep: { duration in
                self.with {
                    $0.now += duration
                    if $0.isOpen, $0.now >= $0.narrowsAt { $0.listed = $0.filtered }
                    $0.onSleep?(&$0)
                }
                try Task.checkCancellation()
            }
        )
    }

    private static let field = TabSearchFocus(id: "field", rawRole: "AXTextField", names: ["Search Tabs"])

    func pressMenuItem(titledAnyOf titles: [String], in app: AppRef, timeout: Duration) async -> MenuCommandOutcome {
        with { state in
            state.presses += 1
            switch state.menu {
            case .missing:
                return .notPressed
            case .uncertainWithCoincidentField(let outcome):
                // The same app now exposes an unrelated search field. No authority
                // to consume it can be inferred from its role or timing.
                state.isOpen = true
                state.listed = state.tabs
                state.filtered = state.tabs
                return outcome
            case .silent:
                return .pressed
            case .stealsFocus:
                state.focus = TabSearchFocus(id: "address", rawRole: "AXTextField", names: ["Edit Address"])
                return .pressed
            case .opens:
                state.isOpen = true
                state.query = ""
                state.selected = 0
                state.listed = state.listsNothing ? [] : state.tabs
                state.filtered = state.listed
                return .pressed
            }
        }
    }

    func isInFront(_ app: AppRef) async -> Bool { with { $0.frontReads += 1; return $0.inFront } }

    func focus(in app: AppRef) async -> TabSearchFocus? {
        with {
            if $0.returnedAt != nil && $0.unknownFocusAfterReturn { return nil }
            if $0.isOpen { $0.openedFocusReads += 1 }
            return $0.isOpen ? ($0.focusWhileOpen ?? Self.field) : $0.focus
        }
    }

    func rows(listedWith field: TabSearchFocus, in app: AppRef) async -> [String]? {
        with {
            $0.rowsReads += 1
            return $0.isOpen && field.id == Self.field.id ? Array($0.listed.prefix(25)) : nil
        }
    }

    func windowTitle(of app: AppRef) async -> String? {
        with { state in
            state.titleReads += 1
            if state.returnedAt != nil { state.now += state.titleReadDelayAfterReturn }
            if state.returnedAt != nil, let returnedTitle = state.returnedTitle { return returnedTitle }
            if let returned = state.returnedAt, state.now - returned < state.titleAfter { return "Loading - Browser" }
            return "\(state.tabs[state.current]) - Browser"
        }
    }

    func send(_ primitive: InputPrimitive) async throws {
        with { state in
            switch primitive {
            case let .typeText(text):
                state.sent.append("type \(text)")
                state.query = text
                let wanted = TabStrip.words(text)
                state.filtered = state.listsNothing ? [] : state.tabs.filter { title in
                    let words = TabStrip.words(title)
                    return wanted.allSatisfy { word in words.contains { $0.contains(word) } }
                }
                state.selected = 0
                // The list narrows 90 ms later, as measured.
                state.narrowsAt = state.now + .milliseconds(90)
            case let .press(combo):
                state.sent.append((try? Action.press(combo).line) ?? combo.key)
                guard state.isOpen else { return }
                if combo.key == "a", state.loseFocusOnSelectAll { state.isOpen = false }
                if combo.key == "down" {
                    state.selected += 1
                    if state.reorderAfterDown { state.filtered.reverse(); state.listed = state.filtered }
                }
                if combo.key == "escape" { state.isOpen = false }
                if combo.key == "return", !state.returnDoesNothing, state.listed.indices.contains(state.selected),
                   let index = state.tabs.firstIndex(of: state.listed[state.selected]) {
                    state.current = index
                    state.isOpen = false
                    state.returnedAt = state.now
                    if state.leavesOnReturn { state.inFront = false }
                }
            default:
                state.sent.append("other")
            }
        }
    }
}

private final class Reports: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [TabSearchReport] = []
    func add(_ report: TabSearchReport) { lock.withLock { all.append(report) } }
    var last: TabSearchReport? { lock.withLock { all.last } }
}

private func search(_ app: SearchBrowser, reports: Reports = Reports()) -> TabSearch {
    var search = TabSearch(menu: app, surface: app, onReport: { reports.add($0) })
    search.clock = app.clock
    return search
}

private func windowsSearch(_ app: SearchBrowser, reports: Reports = Reports()) -> TabSearch {
    var search = TabSearch(menu: app, surface: app, resultListPolicy: .windows, onReport: { reports.add($0) })
    search.clock = app.clock
    return search
}

private func engine(_ app: SearchBrowser, reports: Reports = Reports()) -> TurnRouterEngine {
    var engine = TurnRouterEngine()
    engine.tabSearch = search(app, reports: reports)
    engine.menuCommand = app
    return engine
}

/// The window the owner's browser gives: a toolbar of buttons, and no tab anywhere.
private func noStrip(_ app: AppRef = browser, more: [ScreenElement] = []) -> AccessibilitySnapshot {
    let toolbar = ["New Tab", "51 tabs out of view", "Open and recently closed", "Downloads"].enumerated().map {
        ScreenElement(id: ElementID(rawValue: "b\($0.offset)"), role: .button, rawRole: "AXButton",
                      label: $0.element, depth: 2)
    }
    let elements = [ScreenElement(id: ElementID(rawValue: "w"), role: .window, rawRole: "AXWindow", depth: 0),
                    ScreenElement(id: ElementID(rawValue: "g"), role: .group, rawRole: "AXGroup", depth: 1)]
    return AccessibilitySnapshot(app: app, elements: elements + toolbar + more, capturedAt: Date())
}

/// The route of a final request made on purpose, as the app asks it.
private func route(_ text: String, on app: SearchBrowser, screen: AccessibilitySnapshot = noStrip(),
                   reports: Reports = Reports(), windowsResultList: Bool = false) async throws -> RouteDecision {
    var router = engine(app, reports: reports)
    if windowsResultList { router.tabSearch = windowsSearch(app, reports: reports) }
    return try await router.route(
        transcript: LoopTestFixtures.transcript(text), snapshot: screen, screenImage: nil,
        context: RouterSessionContext(sessionOpen: true), speculated: nil)
}

private func lines(_ decision: RouteDecision) -> [String]? {
    guard case let .steps(steps, _, .local) = decision else { return nil }
    return steps.compactMap { try? $0.action.line }
}

private func said(_ decision: RouteDecision) -> String? {
    guard case let .unableToDecide(message, _) = decision else { return nil }
    return message
}

private let wikipedia = [
    "Receita de pão - Cozinha", "Brasil – Wikipédia", "Caixa de entrada", "Argentina – Wikipédia",
    "Chile – Wikipédia", "Banco Central do Brasil",
]

@Suite("Tabs by name through the app's tab search")
struct TabSearchTests {
    @Test func theFirstRowThatAnswersIsChosenWithArrowsAndReturn() async throws {
        let app = SearchBrowser(wikipedia) { $0.current = 5 }
        let reports = Reports()

        let decision = try await route("vai para a aba da Wikipédia", on: app, reports: reports)

        #expect(app.sent == ["type wikipedia", "press return"])
        #expect(app.title == "Brasil – Wikipédia")
        #expect(!app.isOpen)
        // Nothing opened and nothing left to run but the mark "próxima" goes on from.
        #expect(lines(decision) == ["wait 0"])
        #expect(reports.last?.end == .switched)
        #expect(reports.last?.matched == 3)
        #expect(app.presses == 1)
        // The whole search, in the browser's own time: under the 900 ms asked for.
        #expect(app.with { $0.now } < .milliseconds(400))
    }

    @Test func theArrowsGoDownToTheRowThatAnswers() async throws {
        // The filter keeps both, and only the second title says the name as asked.
        let app = SearchBrowser(["Banco Central do Brasil", "Clima no Brasil hoje", "Banco do Brasil - Acesso"])

        _ = try await route("vai para a aba do banco do brasil", on: app)

        #expect(app.sent == ["type banco do brasil", "press down", "press return"])
        #expect(app.title == "Banco do Brasil - Acesso")
    }

    @Test func windowsNeverSendsEscapeToAnUnrelatedFocusedControl() async throws {
        for menu: SearchBrowser.Menu in [.stealsFocus, .silent] {
            let app = SearchBrowser(["Home", "Banco do Brasil"]) { $0.menu = menu }
            let reports = Reports()
            let result = try await route("vai para a aba do banco do brasil", on: app, reports: reports,
                                         windowsResultList: true)
            #expect(reports.last?.end == .unconfirmed)
            #expect(said(result) != nil)
            #expect(app.sent.isEmpty)
        }
    }

    @Test func unconfirmedOrDeniedMenuCannotClaimACoincidentField() async throws {
        for outcome: MenuCommandOutcome in [.unconfirmed, .blockedBeforeCommand] {
            let app = SearchBrowser(["Home", "Banco do Brasil"]) { $0.menu = .uncertainWithCoincidentField(outcome) }
            let reports = Reports()
            // Route the whole synthetic turn, not only the menu primitive.
            let result = try await route("vai para a aba do banco do brasil", on: app, reports: reports,
                                         windowsResultList: true)
            #expect(reports.last?.end == .unconfirmed)
            #expect(said(result) != nil)
            #expect(app.isOpen)
            #expect(app.sent.isEmpty)
            #expect(app.with { $0.openedFocusReads } == 0)
            #expect(app.with { $0.rowsReads } == 0)
        }
    }

    /// A page changes its title while the unfiltered list is still on display.
    /// The wanted tab's own title only becomes available when the results arrive.
    @Test func windowsWaitsPastAnUnrelatedRepaintBeforeDecidingAbsence() async throws {
        let app = SearchBrowser(["Home", "Inbox", "Loading"]) {
            $0.onSleep = { state in
                guard !state.query.isEmpty else { return }
                state.tabs[2] = "Work"
                state.filtered = ["Work"]
                if state.now < state.narrowsAt { state.listed[1] = "Inbox (1)" }
            }
        }
        let report = try await windowsSearch(app).run(name: ["work"], query: "work", closing: false, in: browser)
        #expect(report.end == .switched)
        #expect(report.rows == 1)
        #expect(app.sent == ["type work", "press return"])
        #expect(app.title == "Work")
    }

    @Test func windowsReadsAReusedFieldIDAsNewBeforeAnyCleanupKey() async throws {
        let app = SearchBrowser(["Home", "Inbox"]) {
            $0.onSleep = { state in
                guard !state.query.isEmpty else { return }
                state.listed = []
                state.focusWhileOpen = TabSearchFocus(id: "field", rawRole: "AXTextField",
                                                       names: ["Edit address"], isInPage: true)
            }
        }
        let r = try await windowsSearch(app).run(name: ["work"], query: "work", closing: false, in: browser)
        #expect(r.end == .unconfirmed)
        #expect(app.isOpen && app.sent == ["type work"])
    }

    @Test func windowsOnlyDismissesAPositivelyOpenedFieldAfterStableNoMatch() async throws {
        for wasOpen in [false, true] {
            let app = SearchBrowser(["Home", "Inbox"]) {
                $0.isOpen = wasOpen
                $0.listed = $0.tabs
                $0.filtered = $0.tabs
            }
            let r = try await windowsSearch(app).run(name: ["work"], query: "work", closing: false, in: browser)
            #expect(r.end == .notFound)
            #expect(app.sent.filter { $0 == "press escape" }.count == (wasOpen ? 0 : 1))
            #expect(app.isOpen == wasOpen)
        }
    }

    @Test func windowsDoesNotTreatAnUnfilteredOrOscillatingListAsAbsence() async throws {
        for oscillates in [false, true] {
            let app = SearchBrowser(["Home", "Inbox", "Draft"]) {
                $0.onSleep = { state in
                    guard !state.query.isEmpty else { return }
                    // Same cardinality, different label or order; never settled results.
                    state.listed = state.tabs
                    if oscillates && state.now.components.attoseconds / 10_000_000_000_000_000 % 2 == 0 {
                        state.listed.reverse()
                    }
                }
            }
            let report = try await windowsSearch(app).run(name: ["work"], query: "work", closing: false, in: browser)
            #expect(report.end == .unconfirmed)
            #expect(report.milliseconds == 500)
            #expect(app.sent == ["type work"])
        }
    }

    @Test func windowsDistinguishesAStableEmptyResultFromATransientBlank() async throws {
        for transient in [false, true] {
            let app = SearchBrowser(["Home", "Inbox", "Work"]) {
                $0.onSleep = { state in
                    guard !state.query.isEmpty else { return }
                    if !transient || state.now < .milliseconds(130) { state.listed = [] }
                }
            }
            let report = try await windowsSearch(app).run(name: ["work"], query: "work", closing: false, in: browser)
            #expect(report.end == (transient ? .switched : .notFound))
            #expect(app.sent == (transient ? ["type work", "press return"] : ["type work", "press escape"]))
            if !transient { #expect(report.milliseconds >= 250) }
        }
    }

    @Test func windowsAResultReturnedAfterTheDeadlineNeverCommits() async throws {
        let app = SearchBrowser(["Home", "Work", "Inbox"]) {
            $0.onSleep = { state in
                if !state.query.isEmpty, state.now == .milliseconds(100) {
                    // Simulate an observation yielding after the deadline, not
                    // a real blocking provider call. No native input takes place.
                    state.now = .milliseconds(650)
                }
            }
        }
        let report = try await windowsSearch(app).run(name: ["work"], query: "work", closing: false, in: browser)
        #expect(report.end == .unconfirmed)
        #expect(app.sent == ["type work"])
    }

    @Test func windowsAcceptsAShortenedResultWithAnAddressOnlySibling() async throws {
        let app = SearchBrowser(["Home", "Work", "Budget", "Calendar"]) {
            $0.onSleep = { state in
                if !state.query.isEmpty, state.now >= state.narrowsAt { state.listed = ["Budget", "Work"] }
            }
        }
        let report = try await windowsSearch(app).run(name: ["work"], query: "work", closing: false, in: browser)
        #expect(report.end == .switched)
        #expect(app.sent == ["type work", "press down", "press return"])
        #expect(report.milliseconds < 250)
    }

    @Test func windowsRechecksTheSettledListAfterNavigation() async throws {
        let app = SearchBrowser(["Banco Central do Brasil", "Clima no Brasil hoje", "Banco do Brasil - Acesso"]) {
            $0.reorderAfterDown = true
        }
        let report = try await windowsSearch(app).run(name: ["banco", "do", "brasil"],
            query: "banco do brasil", closing: true, in: browser)
        #expect(report.end == .unconfirmed)
        #expect(app.sent.contains("press down"))
        #expect(!app.sent.contains("press return"))
    }

    @Test func windowsCancellationDuringAnUnsettledRepaintNeverCommits() async throws {
        let box = TaskBox()
        let app = SearchBrowser(["Home", "Inbox", "Work"]) {
            $0.onSleep = { state in
                guard !state.query.isEmpty else { return }
                state.listed = ["Home", "Inbox (1)", "Work"]
                if state.now >= .milliseconds(80) { box.task?.cancel() }
            }
        }
        let task = Task {
            await box.wait()
            return try await windowsSearch(app).run(name: ["work"], query: "work", closing: true, in: browser)
        }
        box.set(task)
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(app.sent == ["type work"])
    }

    @Test func doesNotCommitWhenMatchingRowMovedAfterArrow() async throws {
        let app = SearchBrowser(["Banco Central do Brasil", "Clima no Brasil hoje", "Banco do Brasil - Acesso"]) {
            $0.reorderAfterDown = true
        }
        let reports = Reports()
        _ = try await route("vai para a aba do banco do brasil", on: app, reports: reports)
        #expect(app.sent.contains("press down"))
        #expect(!app.sent.contains("press return"))
        #expect(reports.last?.end == .unconfirmed)
    }

    @Test func doesNotTypeWhenSelectAllLostFocus() async throws {
        let app = SearchBrowser(["Home", "Work"]) {
            $0.isOpen = true
            $0.listed = $0.tabs
            $0.filtered = $0.tabs
            $0.loseFocusOnSelectAll = true
        }
        let result = try await search(app).run(name: ["work"], query: "work", closing: false, in: browser)
        #expect(result.end == .focusLost)
        #expect(!app.sent.contains("type work"))
    }

    @Test func longerTitleWithSamePrefixIsNotProofToClose() async throws {
        let app = SearchBrowser(["Home", "Work"]) { $0.returnedTitle = "Work plans - Browser" }
        let result = try await search(app).run(name: ["work"], query: "work", closing: true, in: browser)
        #expect(app.sent.contains("press return"))
        #expect(result.end == .unconfirmed)
    }

    @Test func aTabThatIsNotThereEndsAtOnceWithAShortSentence() async throws {
        let app = SearchBrowser(wikipedia)
        let reports = Reports()

        let decision = try await route("vai para a aba do banco azul", on: app, reports: reports)

        #expect(said(decision) == SpokenMessages.tabNotFound(name: "banco azul", said: "vai para a aba do banco azul"))
        #expect(app.sent == ["type banco azul", "press escape"])
        #expect(!app.isOpen)
        #expect(reports.last?.end == .notFound)
    }

    @Test func theSentenceTakesTheArticleAndTheSpellingThatWereSaid() {
        let pt = ["pt-BR"], en = ["en-US"]
        #expect(SpokenMessages.tabNotFound(name: "banco", said: "Vai para a aba do Banco.", preferredLanguages: pt)
            == "Não achei a aba do Banco.")
        #expect(SpokenMessages.tabNotFound(name: "wikipedia", said: "aba da Wikipédia", preferredLanguages: pt)
            == "Não achei a aba da Wikipédia.")
        #expect(SpokenMessages.tabNotFound(name: "he did", said: "clica na aba He Did", preferredLanguages: pt)
            == "Não achei a aba “He Did”.")
        #expect(SpokenMessages.tabNotFound(name: "bank", said: "go to the bank tab", preferredLanguages: en)
            == "I couldn't find the bank tab.")
    }

    @Test func aKnownSiteOpensOnlyAfterTheListShowsNoTabOfIt() async throws {
        let there = SearchBrowser(["Caixa de entrada", "(3) YouTube"])
        let found = try await route("vai para a aba do you tube", on: there)
        // Typed as the site writes itself.
        #expect(there.sent == ["type youtube", "press return"])
        #expect(lines(found) == ["wait 0"])

        let missing = SearchBrowser(["Caixa de entrada"])
        let opened = try await route("vai para a aba do youtube", on: missing)
        #expect(missing.sent == ["type youtube", "press escape"])
        #expect(lines(opened)?.first?.hasPrefix("open-url") == true, "\(String(describing: lines(opened)))")
    }

    @Test func aCloseGoesThereAndClosesOnlyOnceTheWindowShowsIt() async throws {
        let app = SearchBrowser(wikipedia)

        let decision = try await route("fecha a aba do banco central", on: app)

        #expect(app.title == "Banco Central do Brasil")
        #expect(lines(decision) == ["press cmd+w"])
    }

    /// "Fecha o <name>" in a browser that shows no strip: only a tab of that very name is gone to and closed.
    @Test func aNameAloneClosesOnlyTheTabOfThatName() async throws {
        let there = SearchBrowser(["Caixa de entrada", "Como crescer no YouTube - Blog da Ana", "Gatos dormindo - YouTube"])
        #expect(lines(try await route("Fecha o YouTube?", on: there)) == ["press cmd+w"])
        #expect(there.title == "Gatos dormindo - YouTube")

        let mentioned = SearchBrowser(["Caixa de entrada", "Como crescer no YouTube - Blog da Ana"])
        let nothing = try await route("Fecha o YouTube?", on: mentioned)
        #expect(said(nothing) == SpokenMessages.nothingOpenByThatName("youtube", said: "Fecha o YouTube?"))
        #expect(mentioned.title == "Caixa de entrada" && !mentioned.isOpen)

        let two = SearchBrowser(["Caixa de entrada", "Gatos - YouTube", "Cães - YouTube"])
        #expect(said(try await route("Fecha o YouTube?", on: two)) == SpokenMessages.tabAmbiguous(name: "youtube", said: "Fecha o YouTube?"))
        #expect(two.title == "Caixa de entrada")
    }

    /// The search opens in front of the person: a common noun ("a conta") is no reason for it.
    @Test func aCommonNounOpensNoSearch() async throws {
        let app = SearchBrowser(["Caixa de entrada", "Conta"])
        _ = try? await route("fecha a conta", on: app)
        #expect(app.presses == 0 && app.sent.isEmpty && app.title == "Caixa de entrada")
    }

    /// An app of that name that is not running does not hide the tab of the same name, and is not opened to be closed.
    @Test func anAppThatIsNotRunningComesAfterTheTabs() async throws {
        struct Apps: FastPathApplicationResolving {
            func resolveApplication(named name: String) -> FastPathApplication? {
                name == "mensageiro" ? FastPathApplication(displayName: "Mensageiro", bundleID: "app.mensageiro") : nil
            }
            func resolveExactApplication(named name: String) -> FastPathApplication? { resolveApplication(named: name) }
            func isApplicationRunning(bundleID: String) -> Bool? { false }
        }
        func close(_ app: SearchBrowser) async throws -> RouteDecision {
            var engine = engine(app)
            engine.fastPath = FastPathEngine(appResolver: Apps())
            return try await engine.route(
                transcript: LoopTestFixtures.transcript("fecha o Mensageiro"), snapshot: noStrip(), screenImage: nil,
                context: RouterSessionContext(sessionOpen: true), speculated: nil)
        }
        #expect(lines(try await close(SearchBrowser(["Caixa de entrada", "(2) Mensageiro"]))) == ["press cmd+w"])
        #expect(said(try await close(SearchBrowser(["Caixa de entrada"]))) == SpokenMessages.applicationNotRunning(name: "Mensageiro"))
    }

    @Test func whatIsNotOpenIsSaidInBothLanguages() {
        #expect(SpokenMessages.nothingOpenByThatName("x", said: "Fecha o X?", preferredLanguages: ["pt-BR"])
            == "Não achei nenhuma aba desta janela nem app aberto com o nome “X”. Não fechei nada.")
        #expect(SpokenMessages.nothingOpenByThatName("x", said: "close X", preferredLanguages: ["en-US"])
            == "I found no tab in this window and no open app called “X”. I closed nothing.")
    }

    @Test func nothingIsClosedWhenTheWindowDoesNotShowTheTab() async throws {
        let app = SearchBrowser(wikipedia) { $0.returnDoesNothing = true }

        let decision = try await route("fecha a aba do banco central", on: app)

        #expect(said(decision) == SpokenMessages.tabNotConfirmed())
        #expect(!app.sent.contains("press cmd+w"))
    }

    @Test(arguments: [(Duration.milliseconds(1_500), 1_500), (.seconds(60), 2_500)])
    func aSleepingTabIsAChangeMade(titleAfter: Duration, waited: Int) async throws {
        let app = SearchBrowser(wikipedia) { $0.titleAfter = titleAfter }
        let reports = Reports()

        let decision = try await route("vai para a aba do banco central", on: app, reports: reports)

        #expect(said(decision) == nil)
        #expect(reports.last?.end == .switched)
        #expect(!app.sent.contains("press escape"))
        // The answer leaves as soon as the title changes, and never later than the longer wait.
        let spent = app.with { $0.now - ($0.returnedAt ?? .zero) }
        #expect(spent >= .milliseconds(waited) && spent < .milliseconds(waited + 100))
    }

    @Test func windowsTabSwitchRequiresTheWholeCurrentTitleAndKnownFocus() async throws {
        for title in ["Work archive - Browser", "Work? - Browser", "Other - Browser", "Work - Browser News"] {
            let app = SearchBrowser(["Home", "Work"]) { $0.returnedTitle = title }
            let report = try await windowsSearch(app).run(name: ["work"], query: "work", closing: false, in: browser)
            #expect(report.end == .unconfirmed)
            #expect(app.sent == ["type work", "press return"])
        }
        let blind = SearchBrowser(["Home", "Work"]) { $0.unknownFocusAfterReturn = true }
        let blindReport = try await windowsSearch(blind).run(name: ["work"], query: "work", closing: false, in: browser)
        #expect(blindReport.end == .unconfirmed)
        #expect(blind.sent == ["type work", "press return"])
    }

    @Test func windowsTabTitleReceiptsPreserveNumericPrefixesAndLabelPunctuation() {
        #expect(!TabSearch.windowsTitle("2025 Work - Browser", isRow: "2024 Work", in: browser))
        #expect(!TabSearch.windowsTitle("Work! - Browser", isRow: "Work?", in: browser))
        #expect(!TabSearch.windowsTitle("Work - Other - Browser", isRow: "Work", in: browser))
        #expect(!TabSearch.windowsTitle("Work", isRow: "Work", in: browser))
        #expect(TabSearch.windowsTitle("Revisão – 午後 — Browser", isRow: "Revisa\u{0303}o – 午後", in: browser))
    }

    @Test func windowsTabSwitchNeedsTimelyEvidenceAndNeverReplaysTheDispatch() async throws {
        for closing in [false, true] {
            let bound: Duration = closing ? .milliseconds(700) : .milliseconds(2_500)
            let accepted = SearchBrowser(["Home", "Work"]) { $0.titleAfter = bound }
            let r = try await windowsSearch(accepted).run(name: ["work"], query: "work", closing: closing, in: browser)
            #expect(r.end == .switched)
            #expect(accepted.sent == ["type work", "press return"])

            let late = SearchBrowser(["Home", "Work"]) { $0.titleReadDelayAfterReturn = bound + .milliseconds(1) }
            let invalid = try await windowsSearch(late).run(name: ["work"], query: "work", closing: closing, in: browser)
            #expect(invalid.end == .unconfirmed)
            #expect(late.sent == ["type work", "press return"])
        }
    }

    @Test func stoppingAWindowsTabReceiptWaitNeverReportsSuccessOrSendsAnotherKey() async throws {
        let app = SearchBrowser(["Home", "Work"]) { $0.titleAfter = .seconds(60) }
        let holder = TaskBox()
        app.with { $0.onSleep = { state in if state.returnedAt != nil { holder.task?.cancel() } } }
        let task = Task {
            await holder.wait()
            return try await windowsSearch(app).run(name: ["work"], query: "work", closing: false, in: browser)
        }
        holder.set(task)
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(app.sent == ["type work", "press return"])
    }

    @Test func windowsHiddenTabRouteIsPassiveEvenWhenAnOldSearchFieldIsAlreadyOpen() async throws {
        for request in ["vai para a aba do youtube", "fecha a aba do youtube", "fecha o YouTube"] {
            let b = SearchBrowser(["Home", "YouTube"]) {
                $0.isOpen = true
                $0.listed = $0.tabs
                $0.filtered = $0.tabs
            }
            let decision = FakeDecisionProvider(failure: .network("No decision call allowed"))
            let planner = FakeGeneratorProvider(failure: .network("No planner call allowed"))
            var router = TurnRouterEngine(decisionProvider: decision, generator: planner, plannerSpeculationEnabled: false)
            router.menuCommand = b
            router.visibleTabsOnly = true
            // Deliberately leave a previously constructed driver installed:
            // visible-only must win before reading it, including on an older call.
            router.tabSearch = windowsSearch(b)
            var screen = noStrip()
            screen.windowTitle = "YouTube - Browser"
            let result = try await router.route(
                transcript: LoopTestFixtures.transcript(request), snapshot: screen, screenImage: nil,
                context: RouterSessionContext(sessionOpen: true), speculated: nil)
            #expect(said(result) == (request.hasPrefix("fecha") ? SpokenMessages.tabNotConfirmed() : SpokenMessages.tabSwitchNotConfirmed()))
            #expect(b.sent.isEmpty && b.presses == 0 && b.isOpen)
            #expect(await decision.recordedRequests().isEmpty)
            #expect(planner.recordedRequests().isEmpty)
            #expect(b.with { $0.openedFocusReads == 0 && $0.rowsReads == 0 && $0.titleReads == 0 && $0.frontReads == 0 })
        }
    }

    @Test func windowsNamedTabWithoutAnObservationHasNoReadActionOrPlannerFallback() async throws {
        for (intent, reason) in [(ScreenIntent.tab(.named("youtube", site: URL(string: "https://youtube.com"))), SpokenMessages.tabSwitchNotConfirmed()),
                                 (.closeTab(name: "youtube"), SpokenMessages.tabNotConfirmed())] {
            let b = SearchBrowser(["Home", "YouTube"])
            let decision = FakeDecisionProvider(failure: .network("No decision call allowed"))
            let planner = FakeGeneratorProvider(failure: .network("No planner call allowed"))
            var router = TurnRouterEngine(decisionProvider: decision, generator: planner, plannerSpeculationEnabled: false)
            router.tabSearch = windowsSearch(b)
            router.visibleTabsOnly = true
            let result = try await router.screenIntentDecision(intent,
                transcript: LoopTestFixtures.transcript("youtube"), snapshot: nil, screenImage: nil,
                screenImageFrameInPoints: nil, context: RouterSessionContext(sessionOpen: true))
            guard let result else { Issue.record("An unavailable named tab must terminate here."); return }
            #expect(said(result) == reason)
            let request: String
            if case .closeTab = intent { request = "fecha a aba do youtube" } else { request = "vai para a aba do youtube" }
            let routed = try await router.route(transcript: LoopTestFixtures.transcript(request), snapshot: nil,
                screenImage: nil, context: RouterSessionContext(sessionOpen: true), speculated: nil)
            #expect(said(routed) == reason)
            #expect(await decision.recordedRequests().isEmpty)
            #expect(planner.recordedRequests().isEmpty)
            #expect(b.sent.isEmpty && b.presses == 0 && b.with { $0.frontReads == 0 && $0.titleReads == 0 })
        }
    }

    @Test func windowsVisibleTabStillReturnsOnlyTheNamedElementActionForTheExecutor() async throws {
        let b = SearchBrowser(["Home", "YouTube"])
        let strip = ScreenElement(id: ElementID(rawValue: "strip"), role: .group, rawRole: "AXTabGroup", depth: 1)
        let tab = ScreenElement(id: ElementID(rawValue: "yt-tab"), role: .tab, rawRole: "AXRadioButton", subrole: "AXTabButton",
                                label: "YouTube", isSelected: false, actions: ["AXPress"], parent: strip.id, depth: 2)
        var router = engine(b)
        router.visibleTabsOnly = true
        let result = try await router.route(transcript: LoopTestFixtures.transcript("vai para a aba do youtube"),
            snapshot: noStrip(more: [strip, tab]), screenImage: nil, context: RouterSessionContext(sessionOpen: true),
            speculated: nil)
        guard case let .steps(steps, _, .local) = result else {
            Issue.record("A visible tab should return its existing gated step."); return
        }
        #expect(steps.map(\.action) == [.performElementAction(tab.id, name: "AXPress")])
        #expect(b.presses == 0 && b.sent.isEmpty)
    }

    @Test func aChangeFailsWhenAnotherAppComesForward() async throws {
        let app = SearchBrowser(wikipedia) { $0.leavesOnReturn = true }
        let reports = Reports()

        let decision = try await route("vai para a aba do banco central", on: app, reports: reports)

        #expect(said(decision) == SpokenMessages.tabSwitchNotConfirmed())
        #expect(reports.last?.end == .unconfirmed)
    }

    @Test func theTabAlreadyInFrontIsTheOneAskedFor() async throws {
        let app = SearchBrowser(wikipedia) { $0.current = 5 }
        let reports = Reports()

        let decision = try await route("vai para a aba do banco central", on: app, reports: reports)

        #expect(app.presses == 0 && app.sent.isEmpty)
        #expect(lines(decision) == ["wait 0"])
        #expect(reports.last?.end == .alreadyInFront)
    }

    /// The page in front is about the site and is not it: saying "done" there would leave the person on the wrong tab.
    @Test(arguments: ["Como crescer no YouTube - Blog da Ana", "O fim do YouTube? | Jornal da Tarde", "Ana no YouTube",
                      "YouTube sai do ar | Jornal da Tarde", "YouTube aumenta o preço do plano"])
    func aTitleThatOnlyMentionsTheNameIsNotTheTab(front: String) async throws {
        for tabs in [[front, "Caixa de entrada", "YouTube"], [front, "Gatos dormindo - YouTube"]] {
            let app = SearchBrowser(tabs)
            let reports = Reports()

            let decision = try await route("vai para a aba do youtube", on: app, reports: reports)

            #expect(app.title == tabs.last)
            #expect(lines(decision) == ["wait 0"])
            #expect(reports.last?.end == .switched)
        }
    }

    /// No other tab answers: the search says so, and it is closed.
    @Test func aTitleThatMentionsTheNameIsTheTabWhenTheSearchPointsAtIt() async throws {
        let app = SearchBrowser(["Caixa de entrada", "Como crescer no YouTube - Blog da Ana"]) { $0.current = 1 }
        let reports = Reports()

        let decision = try await route("vai para a aba do youtube", on: app, reports: reports)

        #expect(app.presses == 1 && !app.isOpen)
        #expect(app.title == "Como crescer no YouTube - Blog da Ana")
        #expect(lines(decision) == ["wait 0"])
        #expect(reports.last?.end == .alreadyInFront)
    }

    /// The name itself, a title that starts with it, or the site at the end of the title.
    @Test(arguments: ["YouTube", "(3) YouTube", "You Tube Music", "Gatos dormindo - YouTube", "Gatos | dormindo | YouTube", "Gatos – YouTube"])
    func aTitleOfTheTabAskedForNeedsNoSearch(front: String) async throws {
        let app = SearchBrowser([front, "YouTube"])
        let reports = Reports()

        _ = try await route("vai para a aba do youtube", on: app, reports: reports)

        #expect(app.presses == 0 && app.sent.isEmpty)
        #expect(app.title == front)
        #expect(reports.last?.end == .alreadyInFront)
    }

    /// Fifteen tabs of one title, with one of them in front: Return may go to any of them and the title never changes.
    @Test func anotherTabOfTheSameTitleIsTheSame() async throws {
        let app = SearchBrowser(Array(repeating: "Painel de vendas do mês", count: 15)) { $0.returnDoesNothing = true }
        let reports = Reports()

        // Not the words as the title has them, so the search opens.
        let decision = try await route("vai para a aba vendas painel", on: app, reports: reports)

        #expect(lines(decision) == ["wait 0"])
        #expect(said(decision) == nil)
        #expect(reports.last?.end == .alreadyInFront && reports.last?.matched == 15)
        #expect(!app.isOpen, "what the search opened is closed")
    }

    /// Every window of a browser ends with its name: that is no tab.
    @Test func theBrowsersOwnNameInTheTitleIsNotTheTab() async throws {
        let app = SearchBrowser(["Caixa de entrada", "Browser de arquivos"])

        _ = try await route("vai para a aba do browser", on: app)

        #expect(app.title == "Browser de arquivos")
        let chrome = AppRef(bundleID: "a", name: "Google Chrome", pid: 1)
        #expect(TabSearch.pageTitle(of: "Mapa - Google Chrome - Ana", in: chrome) == "Mapa")
        #expect(TabSearch.pageTitle(of: "Google - Mapa - Google Chrome", in: chrome) == "Google - Mapa")
        #expect(TabSearch.pageTitle(of: "Mapa", in: chrome) == nil)
    }

    @Test func aCloseStillLooksForEveryTabOfThatName() async throws {
        let app = SearchBrowser(wikipedia) { $0.current = 1 }

        let decision = try await route("fecha a aba da Wikipédia", on: app)

        #expect(said(decision) == SpokenMessages.tabAmbiguous(name: "wikipedia", said: "fecha a aba da Wikipédia"))
    }

    @Test func aSleepingTabIsNeverClosedWithoutItsTitle() async throws {
        let app = SearchBrowser(wikipedia) { $0.titleAfter = .milliseconds(1_500) }

        let decision = try await route("fecha a aba do banco central", on: app)

        #expect(said(decision) == SpokenMessages.tabNotConfirmed())
        #expect(!app.sent.contains("press cmd+w"))
    }

    @Test func aCloseNeverChoosesBetweenDifferentTabs() async throws {
        let app = SearchBrowser(wikipedia)
        let reports = Reports()

        let decision = try await route("fecha a aba da Wikipédia", on: app, reports: reports)

        #expect(said(decision) == SpokenMessages.tabAmbiguous(name: "wikipedia", said: "fecha a aba da Wikipédia"))
        #expect(app.sent == ["type wikipedia", "press escape"])
        #expect(reports.last?.end == .ambiguous)
    }

    @Test(arguments: ["Work", "(2) Work"])
    func equalSearchTitlesStillRepresentDifferentTabs(_ duplicate: String) async throws {
        let app = SearchBrowser(["Home", "Work", duplicate])
        let reports = Reports()
        let request = "close the tab called Work"
        let decision = try await route(request, on: app, reports: reports)

        #expect(said(decision) == SpokenMessages.tabAmbiguous(name: "work", said: request))
        #expect(lines(decision) == nil)
        #expect(app.sent == ["type work", "press escape"])
        #expect(app.title == "Home")
        #expect(reports.last?.matched == 2 && reports.last?.end == .ambiguous)
    }

    /// The tabs were seen neither in the window nor by the search: the site may well be in one of them.
    @Test func withoutTheMenuItemTheRequestIsTheModelsAndNoSiteOpens() async throws {
        let app = SearchBrowser(wikipedia) { $0.menu = .missing }

        let decision = try await route("vai para a aba do youtube", on: app)

        #expect(app.sent.isEmpty)
        #expect(lines(decision)?.contains { $0.hasPrefix("open-url") } != true)
    }

    @Test func aFieldThatNeverAppearsGetsNoKeyAtAll() async throws {
        let app = SearchBrowser(wikipedia) { $0.menu = .silent }
        let reports = Reports()

        let report = try await search(app, reports: reports).run(name: ["brasil"], query: "brasil", closing: false,
                                                                 in: browser)

        #expect(report.end == .noField)
        #expect(app.sent.isEmpty)
        #expect(app.with { $0.now } == .milliseconds(600))
    }

    @Test func aNameIsNeverTypedIntoAnotherField() async throws {
        let app = SearchBrowser(wikipedia) { $0.menu = .stealsFocus }

        let report = try await search(app).run(name: ["brasil"], query: "brasil", closing: false, in: browser)

        #expect(report.end == .noField)
        // Only the Escape for what the press opened.
        #expect(app.sent == ["press escape"])
    }

    @Test func nothingIsSentWhenAnotherAppIsInFront() async throws {
        let app = SearchBrowser(wikipedia) { $0.inFront = false }

        let report = try await search(app).run(name: ["brasil"], query: "brasil", closing: false, in: browser)

        #expect(report.end == .focusLost)
        #expect(app.presses == 0)
        #expect(app.sent.isEmpty)
    }

    @Test func aListThatCannotBeReadIsClosedAndNotTakenForNoTab() async throws {
        let app = SearchBrowser(wikipedia) { $0.listsNothing = true }

        let report = try await search(app).run(name: ["brasil"], query: "brasil", closing: false, in: browser)

        #expect(report.end == .noList)
        #expect(app.sent == ["press escape"])
    }

    @Test func aRequestCancelledHalfwayClosesTheSearchAndSendsNothingElse() async throws {
        let box = TaskBox()
        let app = SearchBrowser(wikipedia) { state in
            // Cancelled while the list narrows, after the name was typed.
            state.onSleep = { state in
                if !state.query.isEmpty { box.task?.cancel() }
            }
        }
        let task = Task { [app] in
            await box.wait()
            return try await search(app).run(name: ["brasil"], query: "brasil", closing: false, in: browser)
        }
        box.set(task)

        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(app.sent == ["type brasil", "press escape"])
        #expect(!app.isOpen)
    }

    @Test func theLogLineSaysCountsAndTimeAndNoTitle() async throws {
        let reports = Reports()
        _ = try await route("vai para a aba da Wikipédia", on: SearchBrowser(wikipedia), reports: reports)

        let line = try #require(reports.last?.logLine)
        #expect(line.hasPrefix("tab search opened=true rows=3 matched=3 ms="))
        #expect(line.hasSuffix(" end=switched"))
        #expect(!line.lowercased().contains("wiki"))
    }

    @Test func aWindowWithItsStripNeverOpensTheSearch() async throws {
        let strip = ScreenElement(id: ElementID(rawValue: "t1"), role: .tab, rawRole: "AXRadioButton",
                                  subrole: "AXTabButton", label: "Caixa de entrada", actions: ["AXPress"], depth: 2)
        let app = SearchBrowser(wikipedia)

        _ = try await route("vai para a aba do youtube", on: app, screen: noStrip(more: [strip]))

        #expect(app.presses == 0)
    }

    @Test func anAppThatIsNoBrowserKeepsItsWay() async throws {
        let app = SearchBrowser(wikipedia)

        _ = try await route("vai para a aba do youtube", on: app, screen: noStrip(files))

        #expect(app.presses == 0)
    }

    @Test func aPagesOwnTabIsPressedToSwitchAndNeverTakenForAClose() async throws {
        let page = [
            ScreenElement(id: ElementID(rawValue: "web"), role: .other, rawRole: "AXWebArea", depth: 1),
            ScreenElement(id: ElementID(rawValue: "p1"), role: .tab, rawRole: "AXRadioButton",
                          subrole: "AXTabButton", label: "Banco Central", actions: ["AXPress"], depth: 2),
        ]
        let switching = SearchBrowser(wikipedia)
        let pressed = try await route("vai para a aba banco central", on: switching, screen: noStrip(more: page))
        #expect(switching.presses == 0)
        #expect(lines(pressed)?.count == 1)

        let closing = SearchBrowser(wikipedia)
        let closed = try await route("fecha a aba banco central", on: closing, screen: noStrip(more: page))
        #expect(closing.presses == 1)
        #expect(lines(closed) == ["press cmd+w"])
        #expect(closing.title == "Banco Central do Brasil")
    }
}

/// Holds a task until it is known to its own body.
private final class TaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Task<TabSearchReport, Error>?
    private let (stream, continuation) = AsyncStream<Void>.makeStream()

    var task: Task<TabSearchReport, Error>? { lock.withLock { stored } }

    func set(_ task: Task<TabSearchReport, Error>) {
        lock.withLock { stored = task }
        continuation.yield()
    }

    func wait() async {
        for await _ in stream { return }
    }
}

/// The whole turn: the real router, gate, coordinator and executor, with the browser that shows no strip.
@Suite("Tabs by name through the app's tab search, the whole turn")
struct TabSearchTurnTests {
    private func coordinator(_ app: SearchBrowser, input: FakeInputDriver, asked: Asked) -> SessionCoordinator {
        let reader = LiveTreeAccessibilityReader(
            app: browser, nodes: noStrip().elements.map { .init(key: $0.id.rawValue, element: $0) }, focusedKey: nil)
        let observer = FakeObserver(snapshot: reader.capture()) { _, index in
            ObservationUpdate(snapshot: reader.capture(), elementsInvalidated: false, generation: UInt64(index + 2))
        }
        let (activity, _) = AsyncStream.makeStream(of: UserInputEvent.self)
        let gate = SafetyStepGate(
            ownProcessIdentity: AgentProcessIdentity(pids: [1], bundleIDPrefixes: ["dev.lumiere"],
                                                     processNames: ["Lumiere"]),
            preferencesStore: InMemoryConfirmationPreferencesStore())
        return SessionCoordinator(
            dependencies: SessionCoordinator.Dependencies(
                router: engine(app), gate: CountingGate(gate: gate, asked: asked),
                executor: ActionExecutor(input: input, applications: FakeApplicationController(), accessibility: reader),
                observer: observer, voice: FakeVoiceIO(), overlay: LoopFakeOverlay(), journal: ActionJournal(),
                eventBus: EventBus(), userActivity: activity),
            configuration: SessionCoordinatorConfiguration(interruptedDisplayDuration: .milliseconds(50)))
    }

    private func keys(_ input: FakeInputDriver) -> [String] {
        input.recordedPrimitives().compactMap {
            if case let .press(combo) = $0 { return try? Action.press(combo).line }
            return nil
        }
    }

    @Test func closingByNameSendsCommandWWithoutAsking() async {
        let app = SearchBrowser(wikipedia), input = FakeInputDriver(), asked = Asked()

        await coordinator(app, input: input, asked: asked)
            .runTurn(transcript: LoopTestFixtures.transcript("fecha a aba do banco central"))

        #expect(app.title == "Banco Central do Brasil")
        #expect(keys(input) == ["press cmd+w"])
        #expect(asked.total == 0)
    }

    @Test func nextGoesOnFromATabFoundByTheSearch() async {
        let app = SearchBrowser(wikipedia), input = FakeInputDriver(), asked = Asked()
        let session = coordinator(app, input: input, asked: asked)

        await session.runTurn(transcript: LoopTestFixtures.transcript("vai para a aba banco central"))
        await session.runTurn(transcript: LoopTestFixtures.transcript("próxima"))

        #expect(keys(input) == ["press ctrl+tab"])
        #expect(asked.total == 0)
    }

    private final class Asked: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func add() { lock.withLock { count += 1 } }
        var total: Int { lock.withLock { count } }
    }

    private struct CountingGate: StepGate {
        let gate: SafetyStepGate
        let asked: Asked

        func evaluate(step: ActionStep, context: StepGateContext) async -> StepGateDecision {
            let decision = await gate.evaluate(step: step, context: context)
            if case .allow = decision {} else { asked.add() }
            return decision
        }
    }
}
