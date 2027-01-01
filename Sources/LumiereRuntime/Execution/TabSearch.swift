import Foundation
import LumiereCore
import LumierePlatform

/// The element holding the keyboard focus, as a search of open tabs needs it.
public struct TabSearchFocus: Hashable, Sendable {
    /// Tells one element from another while the search runs.
    public var id: String
    public var rawRole: String
    /// Its title, placeholder and description.
    public var names: [String]
    /// The element belongs to a page shown in the window, not to the app's own interface.
    public var isInPage: Bool

    public init(id: String, rawRole: String, names: [String], isInPage: Bool = false) {
        self.id = id
        self.rawRole = rawRole
        self.names = names
        self.isInPage = isInPage
    }
}

/// What a search of an app's open tabs takes from the system: the focus, what is listed beside it, the window's
/// title and the keys. Nothing else of the screen is read.
public protocol TabSearchSurface: Sendable {
    func isInFront(_ app: AppRef) async -> Bool
    func focus(in app: AppRef) async -> TabSearchFocus?
    /// The titles listed after `field` in the group that holds it; nil when `field` no longer has the focus.
    func rows(listedWith field: TabSearchFocus, in app: AppRef) async -> [String]?
    func windowTitle(of app: AppRef) async -> String?
    func send(_ primitive: InputPrimitive) async throws
}

/// How one search of the open tabs ended, for the log: counts, time and a tag, never a title or a name.
public struct TabSearchReport: Hashable, Sendable {
    public enum End: String, Sendable {
        /// The tab asked for is in front: its title says so, or, for a change of tab only, the search closed on
        /// Return and the title is still to come.
        case switched
        /// The tab in front already is the one asked for, or has the very title of the row chosen: nothing to go to.
        case alreadyInFront
        /// Return was sent and the window's title does not show the tab; for a change of tab, only when the search
        /// also stayed open or another app came forward.
        case unconfirmed
        /// The list was read and no title answers to the name.
        case notFound
        /// A close, and tabs with different titles answer alike.
        case ambiguous
        /// The search could not be used: no menu item, no field, no list, the focus gone, or a key refused.
        case noMenu, noField, noList, focusLost, inputFailed

        var isUnavailable: Bool {
            switch self {
            case .noMenu, .noField, .noList, .focusLost, .inputFailed: true
            case .switched, .alreadyInFront, .unconfirmed, .notFound, .ambiguous: false
            }
        }
    }

    public var opened = false
    public var rows = 0
    public var matched = 0
    public var milliseconds = 0
    public var end = End.noMenu

    public var logLine: String {
        "tab search opened=\(opened) rows=\(rows) matched=\(matched) ms=\(milliseconds) end=\(end.rawValue)"
    }
}

/// Finds an open tab with the app's own tab search, for a window whose tab strip cannot be read: the menu item,
/// the field it opens, the name typed there, the list it narrows, arrows and Return.
///
/// Generic: nothing names an app. Keys go only to the field that appeared after the press, in the same app, while
/// it keeps the focus. A cancelled request closes what it opened.
public struct TabSearch: Sendable {
    /// The menu item and the field, as Chromium writes them in English, Brazilian and European Portuguese
    /// (`IDS_SEARCH_TABS` and `IDS_TAB_SEARCH_SEARCH_TABS`). Compared without case, accents or ellipsis.
    public static let titles = ["Search Tabs", "Pesquisar guias", "Pesquisar separadores"]

    static let step = Duration.milliseconds(10)
    static let fieldLimit = Duration.milliseconds(600)
    static let listLimit = Duration.milliseconds(500)
    static let listQuiet = Duration.milliseconds(60)
    /// A list that keeps what it had may not have been narrowed yet.
    static let unchangedQuiet = Duration.milliseconds(250)
    static let confirmLimit = Duration.milliseconds(700)
    /// A change of tab waits this long for the title: a sleeping tab loads before it names itself.
    static let lateTitleLimit = Duration.milliseconds(2_500)
    static let dismissLimit = Duration.milliseconds(200)
    static let menuTimeout = Duration.milliseconds(400)

    /// Only the Windows tab-search surface asynchronously publishes an unfiltered
    /// accessibility list before the browser updates it. Keep the existing default
    /// for the other hosts.
    public enum ResultListPolicy: Sendable { case standard, windows }
    private let resultListPolicy: ResultListPolicy

    public var menu: any MenuCommandPressing
    public var surface: any TabSearchSurface
    public var onReport: (@Sendable (TabSearchReport) -> Void)?
    var clock: RouterClock = .continuous

    public init(menu: any MenuCommandPressing, surface: any TabSearchSurface,
                resultListPolicy: ResultListPolicy = .standard,
                onReport: (@Sendable (TabSearchReport) -> Void)? = nil) {
        self.resultListPolicy = resultListPolicy
        self.menu = menu
        self.surface = surface
        self.onReport = onReport
    }

    /// Brings the tab that answers to `name` to the front, typing `query`. `closing`: the tab will be closed
    /// after, so two distinct rows that answer alike are never chosen between, even if their titles match.
    /// `only`: the titles that may be chosen, when having the name in them is not enough.
    func run(name: [String], query: String, closing: Bool, in app: AppRef,
             only: (@Sendable (String) -> Bool)? = nil) async throws -> TabSearchReport {
        let started = clock.now()
        var report = TabSearchReport()
        var field: TabSearchFocus?
        var ownerOfOpenedField = false
        do {
            report.end = try await search(name: name, query: query, closing: closing, in: app, only: only,
                                          field: &field, ownerOfOpenedField: &ownerOfOpenedField, report: &report)
        } catch {
            // Windows must not detach a cleanup key from the cancelled/failed request.
            if case .standard = resultListPolicy, let field { await dismiss(field, in: app) }
            throw error
        }
        if let field, report.end != .switched {
            switch resultListPolicy {
            case .standard:
                await dismiss(field, in: app)
            case .windows:
                // Only a positively identified field opened by this request, after
                // a settled non-dispatch. Never send cleanup after Stop, uncertainty,
                // to a pre-opened field, or to a recycled ID with another role.
                if ownerOfOpenedField, [.notFound, .ambiguous, .alreadyInFront].contains(report.end),
                   !Task.isCancelled, await holdsFocus(field, in: app), !Task.isCancelled,
                   let escape = try? Self.key("escape") {
                    // Once only: no detached work or fallback if dispatch is uncertain.
                    try? await send(.press(escape))
                }
            }
        }
        let spent = (clock.now() - started).components
        report.milliseconds = Int(spent.seconds * 1000 + spent.attoseconds / 1_000_000_000_000_000)
        onReport?(report)
        return report
    }

    private func search(name: [String], query: String, closing: Bool, in app: AppRef, only: (@Sendable (String) -> Bool)?,
                        field: inout TabSearchFocus?, ownerOfOpenedField: inout Bool, report: inout TabSearchReport) async throws
        -> TabSearchReport.End {
        try Task.checkCancellation()
        guard await surface.isInFront(app) else { return .focusLost }
        // A close goes on: other tabs may answer to the name as well.
        let page = closing ? nil : await surface.windowTitle(of: app).flatMap { Self.pageTitle(of: $0, in: app) }
        if let page, Self.isTitle(page, of: name) { return .alreadyInFront }
        let before = await surface.focus(in: app)
        // Already open: pressing the item again would close it. What is typed there is replaced.
        let wasOpen = before.map(Self.isSearchField) ?? false
        if !wasOpen {
            let pressed = await menu.pressMenuItem(titledAnyOf: Self.titles, in: app, timeout: Self.menuTimeout)
            if pressed == .notPressed { return .noMenu }
            // Only confirmed dispatch admits discovery of a new field. A coincident
            // search field after an unconfirmed/blocked command is not ours to type
            // into or dismiss, and this result must not fall through to the planner.
            guard pressed == .pressed else { return .unconfirmed }
            ownerOfOpenedField = true
        }

        // The field that appeared after the press, and its list.
        var list: [String] = []
        var other: TabSearchFocus?
        let fieldDeadline = clock.now() + Self.fieldLimit
        while true {
            try Task.checkCancellation()
            if let focus = await surface.focus(in: app), wasOpen || focus.id != before?.id {
                if Self.isSearchField(focus) {
                    field = focus
                    report.opened = true
                    list = await surface.rows(listedWith: focus, in: app) ?? []
                    if !list.isEmpty { break }
                } else if before != nil {
                    other = focus
                }
            }
            if clock.now() >= fieldDeadline { break }
            try await clock.sleep(Self.step)
        }
        guard let opened = field else {
            // The Windows menu was pressed, but the field was never identified. An
            // unrelated newly focused control is not ours to dismiss, and possible
            // prior dispatch cannot authorize a planner fallback.
            if case .windows = resultListPolicy { return .unconfirmed }
            // Standard hosts retain their existing handling of an unrelated focus change.
            if other != nil, await surface.isInFront(app) { try await send(.press(Self.key("escape"))) }
            return .noField
        }
        guard !list.isEmpty else { return .noList }

        do {
            guard await holdsFocus(opened, in: app) else { return .focusLost }
            if wasOpen { try await send(.press(Self.key("a", [.command]))) }
            // Select-all is a separate dispatch and can change the focused control.
            if wasOpen, !(await holdsFocus(opened, in: app)) { return .focusLost }
            try await send(.typeText(query))

            let narrowed: [String]
            switch try await settled(from: list, field: opened, in: app, name: name) {
            case .rows(let rows): narrowed = rows
            case .focusLost: return .focusLost
            case .unsettled: return .unconfirmed
            }
            report.rows = narrowed.count
            let scored = narrowed.map { only?($0) == false ? 0 : TabStrip.score(title: $0, name: name) }
            let best = scored.max() ?? 0
            guard best > 0, let first = scored.firstIndex(of: best) else { return .notFound }
            let answering = narrowed.indices.filter { scored[$0] == best }
            report.matched = answering.count
            // A page that only mentions the name does not go before the one that has it.
            let index = answering.first { Self.isTitle(narrowed[$0], of: name) } ?? first
            let chosen = narrowed[index]
            // Equal titles describe separate rows, not interchangeable tabs (for example, two unsaved forms).
            if closing, answering.count > 1 { return .ambiguous }

            // The same title as the tab in front: Return would leave the window as it is, and nothing would confirm it.
            if let page, !Self.comparable(page).isEmpty, Self.comparable(page) == Self.comparable(chosen) { return .alreadyInFront }

            // The first row is the one Return takes: the arrows go from there.
            for _ in 0..<index {
                guard await holdsFocus(opened, in: app) else { return .focusLost }
                try await send(.press(Self.key("down")))
                try await clock.sleep(Self.step)
            }
            guard let now = await surface.rows(listedWith: opened, in: app),
                  await holdsFocus(opened, in: app) else { return .focusLost }
            // Arrow keys select a position, not a title. Do not commit using a stale list.
            guard now == narrowed else { return .unconfirmed }
            try await send(.press(Self.key("return")))
            return try await isInFront(chosen, field: opened, closing: closing, in: app) ? .switched : .unconfirmed
        } catch is CancellationError {
            throw CancellationError()
        } catch LumiereError.cancelled {
            throw CancellationError()
        } catch {
            return .inputFailed
        }
    }

    private enum RowsRead { case rows([String]), focusLost, unsettled }

    /// Keep a settling timeout distinct from a stable empty result: only the latter
    /// can support a Windows "not found" outcome and its possible known-site fallback.
    private func settled(from old: [String], field: TabSearchFocus, in app: AppRef, name: [String]) async throws -> RowsRead {
        let typed = clock.now()
        var last = old
        var changed = typed
        // Cache evidence per observed revision, not per polling interval.
        var matches: Int?
        while true {
            try await clock.sleep(Self.step)
            if case .windows = resultListPolicy { try Task.checkCancellation() }
            guard let rows = await surface.rows(listedWith: field, in: app) else { return .focusLost }
            if case .windows = resultListPolicy { try Task.checkCancellation() }
            let now = clock.now()
            if rows != last {
                last = rows
                changed = now
                matches = nil
            }
            let quiet = now - changed
            switch resultListPolicy {
            case .standard:
                if quiet >= (last == old ? Self.unchangedQuiet : Self.listQuiet) || now - typed >= Self.listLimit {
                    return .rows(last)
                }
            case .windows:
                // A slow provider can return after the virtual/poll deadline. A
                // previously plausible row is not a new timely observation.
                if now - typed > Self.listLimit { return .unsettled }
                if last.isEmpty {
                    // A brief clearing during population does not establish absence.
                    if quiet >= Self.unchangedQuiet {
                        // A stable empty list can permit a known-site fallback. The
                        // field itself must still be the witnessed native search,
                        // even if another control reuses its accessibility ID.
                        guard await holdsFocus(field, in: app) else { return .unsettled }
                        try Task.checkCancellation()
                        guard clock.now() - typed <= Self.listLimit else { return .unsettled }
                        return .rows([])
                    }
                } else if quiet >= Self.listQuiet {
                    if matches == nil {
                        matches = last.reduce(0) { $0 + (TabStrip.score(title: $1, name: name) > 0 ? 1 : 0) }
                    }
                    // A shorter list can include address matches with unrelated visible
                    // titles. A same-size repaint/reorder, on its own, proves no filtering.
                    if let matches, matches > 0,
                       (last.count < old.count || (matches == last.count && quiet >= Self.unchangedQuiet)) {
                        return .rows(last)
                    }
                }
                // Do not issue arrows/Return or open a site when there was no usable
                // settled title. The caller still checks final rows, focus and effect.
                if now - typed >= Self.listLimit { return .unsettled }
            }
        }
    }

    /// Whether Return took: the search closed and the window's title starts with the row's (a browser adds its name
    /// after it). A tab is closed only on that title. A change of tab waits longer for it while the search is closed
    /// and the app in front, and then takes the change as made.
    private func isInFront(_ row: String, field: TabSearchFocus, closing: Bool, in app: AppRef) async throws -> Bool {
        if case .windows = resultListPolicy {
            return try await confirmsWindowsTab(row, field: field, closing: closing, in: app)
        }
        let wanted = Self.comparable(row)
        let typed = clock.now()
        while !wanted.isEmpty {
            try Task.checkCancellation()
            let left = await surface.focus(in: app)?.id != field.id
            let front = await surface.isInFront(app)
            if left, front, let title = await surface.windowTitle(of: app) {
                // A prefix is not an identity: two pages can share the same first words.
                if closing {
                    if let page = Self.pageTitle(of: title, in: app), Self.comparable(page) == wanted { return true }
                } else if Self.comparable(title).starts(with: wanted) {
                    return true
                }
            }
            let waited = clock.now() - typed
            if waited >= Self.confirmLimit, closing || !(left && front) { break }
            if waited >= Self.lateTitleLimit { return true }
            try await clock.sleep(Self.step)
        }
        return false
    }

    /// On Windows, the disappearance of a search field is not evidence that
    /// the requested tab opened. The surface must still attest its original
    /// browser window and an identifiable different focused control. A late
    /// result, an unknown title or a prefix collision remains unconfirmed;
    /// this observer never replays input.
    private func confirmsWindowsTab(_ row: String, field: TabSearchFocus, closing: Bool,
                                    in app: AppRef) async throws -> Bool {
        let deadline = clock.now() + (closing ? Self.confirmLimit : Self.lateTitleLimit)
        while true {
            try Task.checkCancellation()
            guard clock.now() <= deadline, await surface.isInFront(app) else { return false }
            if let focus = await surface.focus(in: app), !focus.id.isEmpty, focus.id != field.id,
               let title = await surface.windowTitle(of: app),
               Self.windowsTitle(title, isRow: row, in: app),
               await surface.focus(in: app)?.id == focus.id,
               await surface.isInFront(app) {
                try Task.checkCancellation()
                return clock.now() <= deadline
            }
            try Task.checkCancellation()
            guard clock.now() < deadline else { return false }
            try await clock.sleep(Self.step)
        }
    }

    /// Keep punctuation and numeric prefixes in the page identity. Only strip
    /// the exact, independently-known browser name at the end of the title;
    /// unknown owner/profile formatting fails closed rather than guessing.
    static func windowsTitle(_ title: String, isRow row: String, in app: AppRef) -> Bool {
        let trim = CharacterSet.whitespacesAndNewlines
        let actual = title.trimmingCharacters(in: trim)
        let wanted = row.trimmingCharacters(in: trim)
        let owner = app.name.trimmingCharacters(in: trim)
        guard !wanted.isEmpty, !owner.isEmpty else { return false }
        // Swift String equality is canonically equivalent (e.g. accented text).
        return [" - ", " – ", " — "].contains { actual == wanted + $0 + owner }
    }

    private func holdsFocus(_ field: TabSearchFocus, in app: AppRef) async -> Bool {
        guard await surface.isInFront(app) else { return false }
        guard let current = await surface.focus(in: app) else { return false }
        return current.id == field.id && Self.isSearchField(current)
    }

    private func send(_ primitive: InputPrimitive) async throws {
        try Task.checkCancellation()
        try await surface.send(primitive)
    }

    /// Escape, and once more for a field whose first one only empties it. Runs apart from the request, which may
    /// be cancelled by now; nothing is sent when the field no longer has the focus.
    private func dismiss(_ field: TabSearchFocus, in app: AppRef) async {
        await Task.detached { [surface, clock] in
            for _ in 0..<2 {
                guard await surface.isInFront(app), await surface.focus(in: app)?.id == field.id,
                      let escape = try? Self.key("escape") else { return }
                try? await surface.send(.press(escape))
                let deadline = clock.now() + Self.dismissLimit
                while await surface.focus(in: app)?.id == field.id, clock.now() < deadline {
                    try? await clock.sleep(Self.step)
                }
            }
        }.value
    }

    private static func key(_ name: String, _ modifiers: Set<Modifier> = []) throws -> KeyCombo {
        try KeyCombo(key: name, modifiers: modifiers)
    }

    static func isSearchField(_ focus: TabSearchFocus) -> Bool {
        // A page may call a field of its own "Search tabs": the name typed there, and Return, would be the page's.
        guard !focus.isInPage, ["AXTextField", "AXComboBox"].contains(focus.rawRole) else { return false }
        let wanted = titles.map(TabStrip.words)
        return focus.names.map(TabStrip.words).contains { name in wanted.contains { name.starts(with: $0) } }
    }

    /// The page's part of a window title, which a browser ends with its own name (and a profile's after it). Nil when the
    /// title does not carry the application's name: what is the page's is then not known.
    static func pageTitle(of window: String, in app: AppRef) -> String? {
        let name = TabStrip.words(app.name)
        guard !name.isEmpty else { return nil }
        var parts = [window]
        for dash in [" - ", " – ", " — "] { parts = parts.flatMap { $0.components(separatedBy: dash) } }
        guard let end = parts.indices.dropFirst().last(where: { index in
            let words = TabStrip.words(parts[index])
            return !words.isEmpty && (words.allSatisfy(name.contains) || words.starts(with: name))
        }) else { return nil }
        return parts[..<end].joined(separator: " - ")
    }

    /// Whether `title` is that of the tab called `name`, and does not just mention it: its first or its last part is the
    /// name ("Cats - YouTube"), or it is all one part that starts with the name and says little more ("YouTube Music").
    /// "Gmail is down | The News" is another page. Spaces aside, as in `TabStrip.score`.
    static func isTitle(_ title: String, of name: [String]) -> Bool {
        let wanted = name.joined()
        guard !wanted.isEmpty else { return false }
        var parts = [title]
        for mark in [" - ", " – ", " — ", " | ", " · ", " • "] { parts = parts.flatMap { $0.components(separatedBy: mark) } }
        if parts.count > 1, let site = parts.last, TabStrip.words(site).joined() == wanted { return true }
        return [TabStrip.words(parts[0]), comparable(parts[0])].contains { words in
            words.indices.contains { words[...$0].joined() == wanted && words.count - $0 - 1 <= (parts.count > 1 ? 0 : wordsAfterTheName) }
        }
    }

    private static let wordsAfterTheName = 2

    /// A title's words without a leading count of messages ("(3) Gmail").
    static func comparable(_ title: String) -> [String] {
        Array(TabStrip.words(title).drop { $0.allSatisfy(\.isNumber) })
    }
}

// MARK: - The route

extension TurnRouterEngine {
    /// A tab asked for by name in a browser whose window gave no tab strip: the strip was not read, which does not
    /// mean the tab does not exist. Nil when this is not that case or the search cannot be used.
    func tabSearchDecision(
        _ intent: ScreenIntent, transcript: Transcript, snapshot: AccessibilitySnapshot?,
        context: RouterSessionContext, metrics initial: RoutingMetrics, started: ContinuousClock.Instant
    ) async throws -> RouteDecision? {
        if visibleTabsOnly, snapshot == nil {
            let notice: String
            switch intent {
            case .tab(.named): notice = SpokenMessages.tabSwitchNotConfirmed()
            case .closeTab: notice = SpokenMessages.tabNotConfirmed()
            default: return nil
            }
            var metrics = initial
            metrics.totalDuration = started.duration(to: ContinuousClock.now)
            return .unableToDecide(message: notice, metrics: metrics)
        }
        guard visibleTabsOnly || tabSearch != nil, let snapshot, KnownApplications.isBrowser(snapshot.app.bundleID) else { return nil }
        let strips = TabStrip.read(in: snapshot)
        guard !strips.contains(where: { !$0.isInPage }) else { return nil }
        let name: String
        var site: URL?
        var closing = false
        switch intent {
        case let .tab(.named(asked, known)):
            // The one tab of that name inside the page is still pressed where it is.
            if TabStrip.tabs(named: asked, in: strips).count == 1 { return nil }
            (name, site) = (asked, known)
        case let .closeTab(asked):
            (name, closing) = (asked, true)
        default:
            return nil
        }

        if visibleTabsOnly {
            // No fresh per-control execution grant: do not read another title,
            // access a previously-open field, type, or fall back to a planner/URL.
            var metrics = initial
            metrics.totalDuration = started.duration(to: ContinuousClock.now)
            return .unableToDecide(message: closing ? SpokenMessages.tabNotConfirmed() : SpokenMessages.tabSwitchNotConfirmed(), metrics: metrics)
        }
        guard let tabSearch else { return nil }
        let words = TabStrip.words(name)
        guard !words.isEmpty else { return nil }
        // "you tube" is typed as the site writes itself: the app's filter does not join words.
        let joined = words.joined()
        let query = site?.host()?.contains(joined) == true ? joined : words.joined(separator: " ")
        let report = try await tabSearch.run(name: words, query: query, closing: closing, in: snapshot.app)
        guard !report.end.isUnavailable else { return nil }

        var metrics = initial
        metrics.totalDuration = started.duration(to: ContinuousClock.now)
        onScreenIntent?(ScreenIntentReport(kind: ScreenIntentReport.kind(of: intent), outcome: .tabSearch,
                                           candidates: report.matched, duration: metrics.totalDuration))
        func steps(_ action: Action, rationale: String? = nil) -> RouteDecision {
            let step = ActionStep(
                id: UUID(), action: action, rationale: rationale, origin: .fastPath,
                provenance: Self.provenance(for: action, snapshot: snapshot,
                                            snapshotGeneration: context.snapshotGeneration))
            return .steps([step], metrics: metrics, route: .local)
        }
        func say(_ message: String) -> RouteDecision { .unableToDecide(message: message, metrics: metrics) }

        switch report.end {
        case .switched, .alreadyInFront:
            // The close goes through the gate like any step: the tab is confirmed in front by now.
            if closing { return steps(.press(try KeyCombo(key: "w", modifiers: [.command]))) }
            // Nothing left to do; the step keeps "próxima" going on from here.
            return steps(.wait(milliseconds: 0), rationale: TabCommands.switchRationale)
        case .notFound:
            if let site, !closing { return steps(.openURL(site)) }
            return say(SpokenMessages.tabNotFound(name: name, said: transcript.text))
        case .ambiguous:
            return say(SpokenMessages.tabAmbiguous(name: name, said: transcript.text))
        case .unconfirmed:
            return say(closing ? SpokenMessages.tabNotConfirmed() : SpokenMessages.tabSwitchNotConfirmed())
        case .noMenu, .noField, .noList, .focusLost, .inputFailed:
            return nil
        }
    }
}
