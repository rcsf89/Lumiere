import Foundation
import LumiereCore
import LumierePlatform

/// Decides when a UIA value write is unsafe on Windows, kept pure so tests
/// can exercise it without UI Automation.
public enum WindowsTextInsertionPolicy: Sendable {
    public enum Refusal: Hashable, Sendable {
        /// Secure fields never receive agent-typed text.
        case secureField
        /// The target cannot take a UIA value write; keystrokes are the fallback.
        case unsuitable(String)
    }

    public static func refusal(appName: String?, bundleID: String?, subrole: String?) -> Refusal? {
        if subrole == "AXSecureTextField" { return .secureField }
        if KnownApplications.isTerminal(bundleID)
            || (appName.map { KnownApplications.terminalNames.contains($0.lowercased()) } == true) {
            return .unsuitable("terminal emulators do not pass UIA value writes to the shell")
        }
        return nil
    }
}

/// Inserts text through UIA `ValuePattern` on Windows, falling back to
/// keystrokes (via `TextInsertionError.notApplied`) whenever the focused
/// field cannot take a value write safely.
public final class WindowsTextInserter: TextInserter, @unchecked Sendable {
    private let reader: WindowsAccessibilityReader

    public init(reader: WindowsAccessibilityReader) {
        self.reader = reader
    }

    public func insert(_ text: String, in app: AppRef?, into field: ScreenElement) async throws {
        guard !WrittenFieldReading.isSecure(rawRole: field.rawRole, subrole: field.subrole) else {
            throw TextInsertionError.inputRefused
        }
        let live = try await Self.focusOnce { try await self.reader.boundedFocusedElement() }
        // A missing/changed or protected target never authorises fallback keystrokes.
        guard !WrittenFieldReading.isSecure(rawRole: live.rawRole, subrole: live.subrole),
              !WrittenFieldReading.isMasked(live.value) else { throw TextInsertionError.inputRefused }
        if let app, live.app?.pid != app.pid {
            throw TextInsertionError.focusChanged
        }
        if ElementIdentity.mismatch(approved: field, live: live) != nil {
            throw TextInsertionError.focusChanged
        }
        switch WindowsTextInsertionPolicy.refusal(
            appName: live.app?.name, bundleID: live.app?.bundleID, subrole: live.subrole
        ) {
        case .secureField: throw TextInsertionError.inputRefused
        case .unsuitable(let reason): throw TextInsertionError.notApplied(reason)
        case nil: break
        }
        // A non-empty field means a value write would overwrite existing
        // text; refuse so the caller falls back to keystrokes instead.
        guard live.value?.isEmpty == true else {
            throw TextInsertionError.notApplied("focused field is not known to be empty")
        }
        try await Self.dispatchValueOnce { try await self.reader.setValue(text, on: live.id) }
    }

    /// A blocked or expired pre-dispatch read cannot justify fallback or replan.
    /// No mutation is dispatched from the bounded reader.
    static func focusOnce(_ read: () async throws -> ScreenElement?) async throws -> ScreenElement {
        let focused: ScreenElement?
        do {
            focused = try await read()
        } catch is CancellationError {
            throw CancellationError()
        } catch LumiereError.cancelled {
            throw LumiereError.cancelled
        } catch {
            throw TextInsertionError.inputRefused
        }
        try Task.checkCancellation()
        guard let focused else { throw TextInsertionError.focusChanged }
        return focused
    }

    /// Converts the native pre-dispatch vs post-dispatch result without retrying or reading back text.
    static func dispatchValueOnce(_ send: () async throws -> Void) async throws {
        do {
            try await send()
        } catch AccessibilityActionError.notSent {
            throw TextInsertionError.inputRefused
        } catch AccessibilityActionError.unconfirmed {
            throw TextInsertionError.effectUnconfirmed
        }
    }
}
