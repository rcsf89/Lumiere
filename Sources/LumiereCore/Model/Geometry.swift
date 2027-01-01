import Foundation

/// A point in global screen coordinates, in points.
public struct Point: Hashable, Codable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// A size in points.
public struct Size: Hashable, Codable, Sendable {
    public var width: Double
    public var height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
}

/// A rectangle in global screen coordinates, in points.
public struct Rect: Hashable, Codable, Sendable {
    public var origin: Point
    public var size: Size

    public init(origin: Point, size: Size) {
        self.origin = origin
        self.size = size
    }

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.init(origin: Point(x: x, y: y), size: Size(width: width, height: height))
    }

    /// The rectangle center point.
    public var center: Point {
        Point(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
    }

    /// The minimum x coordinate.
    public var minX: Double { origin.x }

    /// The maximum x coordinate.
    public var maxX: Double { origin.x + size.width }

    /// The minimum y coordinate.
    public var minY: Double { origin.y }

    /// The maximum y coordinate.
    public var maxY: Double { origin.y + size.height }

    /// Returns whether the rectangle contains a point.
    ///
    /// Unlike `CGRect.contains`, the maximum x/y edges are inclusive. Accessibility fixtures use
    /// these inclusive bounds, and hit-testing contracts should rely on this documented behavior.
    public func contains(_ point: Point) -> Bool {
        point.x >= minX && point.x <= maxX && point.y >= minY && point.y <= maxY
    }

    /// Returns the intersection with another rectangle, or nil when they do not overlap.
    public func intersection(_ other: Rect) -> Rect? {
        let x1 = max(minX, other.minX)
        let y1 = max(minY, other.minY)
        let x2 = min(maxX, other.maxX)
        let y2 = min(maxY, other.maxY)
        guard x1 < x2, y1 < y2 else { return nil }
        return Rect(x: x1, y: y1, width: x2 - x1, height: y2 - y1)
    }
}

/// A stable display identifier supplied by the platform.
public struct DisplayID: RawRepresentable, Hashable, Codable, Sendable {
    public var rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.rawValue = try container.decode(UInt32.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// Static information about a connected display.
public struct DisplayInfo: Hashable, Codable, Sendable {
    public var id: DisplayID
    public var frame: Rect
    public var scale: Double
    public var isMain: Bool

    public init(id: DisplayID, frame: Rect, scale: Double, isMain: Bool) {
        self.id = id
        self.frame = frame
        self.scale = scale
        self.isMain = isMain
    }
}

/// A reference to a running application.
public struct AppRef: Hashable, Codable, Sendable {
    public var bundleID: String?
    public var name: String
    public var pid: Int32

    public init(bundleID: String? = nil, name: String, pid: Int32) {
        self.bundleID = bundleID
        self.name = name
        self.pid = pid
    }
}

/// An element identifier stable within one accessibility snapshot.
public struct ElementID: RawRepresentable, Hashable, Codable, Sendable, CustomStringConvertible {
    public var rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.rawValue = try container.decode(String.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public var description: String { rawValue }
}

/// A normalized accessibility role; platform-specific roles remain in `rawRole`.
public enum ElementRole: String, CaseIterable, Hashable, Codable, Sendable {
    case button
    case link
    case textField
    case textArea
    case checkbox
    case radio
    case menuItem
    case menu
    case menuBar
    case tab
    case list
    case row
    case cell
    case image
    case staticText
    case window
    case group
    case toolbar
    case scrollArea
    case popUpButton
    case comboBox
    case slider
    case other

    /// Something that does its own thing when clicked.
    public var isControl: Bool {
        switch self {
        case .button, .link, .textField, .textArea, .checkbox, .radio, .menuItem, .menu, .menuBar, .tab, .popUpButton,
             .comboBox, .slider: true
        case .list, .row, .cell, .image, .staticText, .window, .group, .toolbar, .scrollArea, .other: false
        }
    }
}

/// One element in an accessibility snapshot.
public struct ScreenElement: Hashable, Codable, Sendable {
    /// Set by the reader on the buttons of a video's floating (picture-in-picture) window, which are not part of
    /// the window being read.
    public static let floatingPlayerSubrole = "LumiereFloatingPlayer"

    /// What a slider says of itself besides its value, when the reader has it: its ends, and its value in words.
    public var minValue: Double? = nil
    public var maxValue: Double? = nil
    public var valueDescription: String? = nil

    public var id: ElementID
    /// Native identity behind a snapshot-scoped short `id` (Windows UIA
    /// runtime ID). Identity checks and native lookups must use this,
    /// never compare short IDs across snapshots. Nil when `id` already
    /// is the native identity, or when no unambiguous native identity
    /// exists (empty/duplicate runtime ID) and mutation must refuse.
    public var nativeID: ElementID? = nil

    /// Snapshot-scoped short ID (`e1`, `e2`, ...): names an element only
    /// inside the snapshot that assigned it, never a native handle.
    public static func isSnapshotShortID(_ rawValue: String) -> Bool {
        rawValue.count > 1 && rawValue.first == "e" && rawValue.dropFirst().allSatisfy { $0.isNumber && $0.isASCII }
    }

    /// Reader-scoped pinned ID (`pin-1`, ...): names one approved element
    /// in the reader that pinned it, across later snapshots.
    public static func isPinnedID(_ rawValue: String) -> Bool {
        rawValue.hasPrefix("pin-") && rawValue.count > 4
            && rawValue.dropFirst(4).allSatisfy { $0.isNumber && $0.isASCII }
    }

    /// Native identity for native lookups, or nil when this element has
    /// none that may be trusted: a short/pinned `id` without `nativeID`
    /// must refuse, never fall back to the scoped ID as if it were a
    /// native handle. Only an `id` that already is the native identity
    /// (not short, not pinned) stands for itself.
    public var nativeRawValue: String? {
        if let nativeID { return nativeID.rawValue }
        if Self.isSnapshotShortID(id.rawValue) || Self.isPinnedID(id.rawValue) { return nil }
        return id.rawValue
    }

    // `nativeID` is live native evidence, like
    // `AccessibilitySnapshot.windowCaptureIdentity`: never serialised,
    // never restored from a stored snapshot, never shown to a provider.
    private enum CodingKeys: String, CodingKey {
        case minValue, maxValue, valueDescription, id, role, rawRole, subrole, title, label, value
        case placeholder, help, frame, isEnabled, isFocused, isSelected, actions, parent, depth, app
    }
    public var role: ElementRole
    public var rawRole: String
    public var subrole: String?
    public var title: String?
    public var label: String?
    public var value: String?
    public var placeholder: String?
    public var help: String?
    public var frame: Rect?
    public var isEnabled: Bool
    public var isFocused: Bool
    public var isSelected: Bool
    public var actions: [String]
    public var parent: ElementID?
    public var depth: Int
    public var app: AppRef?

    public init(
        id: ElementID,
        role: ElementRole,
        rawRole: String,
        subrole: String? = nil,
        title: String? = nil,
        label: String? = nil,
        value: String? = nil,
        placeholder: String? = nil,
        help: String? = nil,
        frame: Rect? = nil,
        isEnabled: Bool = true,
        isFocused: Bool = false,
        isSelected: Bool = false,
        actions: [String] = [],
        parent: ElementID? = nil,
        depth: Int = 0,
        app: AppRef? = nil
    ) {
        self.id = id
        self.role = role
        self.rawRole = rawRole
        self.subrole = subrole
        self.title = title
        self.label = label
        self.value = value
        self.placeholder = placeholder
        self.help = help
        self.frame = frame
        self.isEnabled = isEnabled
        self.isFocused = isFocused
        self.isSelected = isSelected
        self.actions = actions
        self.parent = parent
        self.depth = depth
        self.app = app
    }
}

/// In-memory identity of the specific native window observed, not just its application.
public struct WindowCaptureIdentity: Hashable, Sendable {
    public let pid: Int32
    public let token: Int
    public let frame: Rect

    public init(pid: Int32, token: Int, frame: Rect) {
        (self.pid, self.token, self.frame) = (pid, token, frame)
    }
}

/// A point-in-time view of the accessibility tree of one application window.
public struct AccessibilitySnapshot: Hashable, Codable, Sendable {
    public var app: AppRef
    public var windowTitle: String?
    public var elements: [ScreenElement]
    public var capturedAt: Date
    public var truncated: Bool
    public var focusedElement: ElementID?
    /// Which web page this is (`PageAddress`), when the application says. Only to tell one page from another: the
    /// address itself is not kept, and no model is shown this.
    public var pageFingerprint: UInt64?
    /// True when everything the page shows is here (`truncated` says otherwise) and something outside it is not: the
    /// last of a list or of a row of tabs may be another one.
    public var offscreenLeftOut: Bool?
    /// Live native evidence, never serialised or restored from old snapshots.
    public var windowCaptureIdentity: WindowCaptureIdentity? = nil
    /// Optional outward-rounded physical UIA mask evidence, never for target
    /// hit-testing, provider serialization or restored observations.
    public var nativePrivacyMaskBounds: [ElementID: Rect]? = nil

    private enum CodingKeys: String, CodingKey {
        case app, windowTitle, elements, capturedAt, truncated, focusedElement, pageFingerprint, offscreenLeftOut
    }

    public init(
        app: AppRef,
        windowTitle: String? = nil,
        elements: [ScreenElement],
        capturedAt: Date,
        truncated: Bool = false,
        focusedElement: ElementID? = nil,
        pageFingerprint: UInt64? = nil
    ) {
        self.app = app
        self.windowTitle = windowTitle
        self.elements = elements
        self.capturedAt = capturedAt
        self.truncated = truncated
        self.focusedElement = focusedElement
        self.pageFingerprint = pageFingerprint
    }

    /// Whether the two are known to be different web pages. An address that could not be read says nothing.
    public func isAnotherPage(than other: AccessibilitySnapshot) -> Bool {
        guard let pageFingerprint, let theirs = other.pageFingerprint else { return false }
        return pageFingerprint != theirs
    }
}

/// The address of a web page, reduced to a number: enough to know that a page is another one, with nothing in it to
/// read (an address can carry a name, a search or a key).
public enum PageAddress {
    public static func fingerprint(of url: URL) -> UInt64 {
        var text = url.absoluteString
        // "#top" is a place in the page; "#/orders/1001" is how some sites say which page it is.
        if let mark = text.firstIndex(of: "#"), !text[mark...].contains("/") { text = String(text[..<mark]) }
        // FNV-1a: the same in every process.
        return text.utf8.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
    }
}

extension ScreenElement {
    /// Whether a click on it does nothing because it is disabled: a greyed button, a menu item, a field. Rows, cells,
    /// texts, images and groups of a sidebar, a list or a file tree often say they are disabled and still take the click.
    public var refusesClicks: Bool {
        !isEnabled && ![.row, .cell, .list, .staticText, .image, .group].contains(role)
    }
}
