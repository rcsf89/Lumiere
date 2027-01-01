import Foundation
import LumiereCore
import LumierePlatform

/// Reads the whole accessibility tree of the document a snapshot shows, only to look for instructions aimed at
/// the agent (`ScreenInstructionDetector`).
///
/// The observation the planner gets is bounded (500 elements) and leaves out elements without an area: a page
/// can hide its instructions past the bound or in a box of zero size. The suspicious-page rule
/// (`SuspiciousPagePolicy`) must not depend on that cut, nor on what part of the snapshot went into the prompt,
/// so the coordinator asks for this reading before the first step that acts on a document.
public protocol PageInstructionScanning: Sendable {
    /// What is known of the whole tree of the document `snapshot` shows, read once per document and kept; nil when it
    /// could not be read. A long page is read in parts: the first is waited for, the others are not.
    func pageInstructionScan(for snapshot: AccessibilitySnapshot) async -> PageInstructionScan?
}

/// A genuine read (including a genuine inability to read) belongs to this request. A retired
/// read supplies no evidence at all; it must not be interpreted as a completed clean or absent page.
enum PageInstructionReadReceipt: Sendable, Equatable {
    case current(PageInstructionScan?)
    case superseded
}

/// Opt-in to generation-bound receipts without changing the existing public reader protocol.
protocol OwnedPageInstructionReading: Sendable {
    func ownedPageInstructionRead(for snapshot: AccessibilitySnapshot) async -> PageInstructionReadReceipt
}

extension PageInstructionScanning {
    func pageInstructionReadReceipt(for snapshot: AccessibilitySnapshot) async -> PageInstructionReadReceipt {
        if let source = self as? any OwnedPageInstructionReading {
            return await source.ownedPageInstructionRead(for: snapshot)
        }
        // Existing readers cannot report supersession. Preserve their historical current(nil) contract.
        return .current(await pageInstructionScan(for: snapshot))
    }
}

/// What the reading of a document's tree found so far.
public struct PageInstructionScan: Sendable, Equatable {
    public var assessment: ScreenInstructionAssessment
    /// False while part of the page was not read: finding nothing says nothing yet.
    public var isWhole: Bool
    /// How many elements were read, in all the parts.
    var elements = 0

    public init(assessment: ScreenInstructionAssessment, isWhole: Bool) {
        self.assessment = assessment
        self.isWhole = isWhole
    }
}

/// The few readings kept by `ScreenObserver`, one per document, oldest dropped first.
struct PageScanCache {
    struct Entry {
        var query: AccessibilityQuery
        var context: PageInstructionReadContext
        var first: Task<PageInstructionReadReceipt, Never>
        /// The latest part, which counts everything read before it.
        var latest: PageInstructionScan?
        /// Parts in a row that read nothing new. One may be a reading that lost its place and began again, and read as much
        /// as the first; after two, what is missing does not answer.
        var idleParts = 0
        var isStuck: Bool { idleParts > 1 }
        var parts = 1
    }

    private(set) var order: [ScreenDocument] = []
    private var entries: [ScreenDocument: Entry] = [:]
    let capacity: Int

    static let defaultCapacity = 8

    init(capacity: Int = PageScanCache.defaultCapacity) {
        self.capacity = max(1, capacity)
    }

    subscript(document: ScreenDocument) -> Entry? { entries[document] }

    mutating func insert(_ entry: Entry, for document: ScreenDocument) {
        if let prior = entries.updateValue(entry, forKey: document) {
            if prior.first != entry.first { prior.first.cancel() }
        } else { order.append(document) }
        while order.count > capacity {
            let dropped = order.removeFirst()
            entries.removeValue(forKey: dropped)?.first.cancel()
        }
    }

    /// Discard only the owner whose native/page identity ceased to match. A replacement may
    /// already have been installed under the same title while the first task was suspended.
    mutating func retire(_ document: ScreenDocument, sweep: UUID?) {
        guard let entry = entries[document], entry.query.sweep == sweep else { return }
        entries.removeValue(forKey: document)?.first.cancel()
        order.removeAll { $0 == document }
    }

    /// Takes in a part of the reading named `sweep`. `counts`: it is one more, and was not cut short for another reading.
    mutating func update(_ document: ScreenDocument, sweep: UUID?, with part: PageInstructionScan, counts: Bool) {
        guard var entry = entries[document], entry.query.sweep == sweep else { return }
        var part = part
        // What was found stays found, whatever the page became since.
        if let before = entry.latest?.assessment, before.probability > part.assessment.probability { part.assessment = before }
        if counts {
            entry.parts += 1
            entry.idleParts = entry.latest?.elements == part.elements ? entry.idleParts + 1 : 0
        }
        entry.latest = part
        entries[document] = entry
    }

    /// A part that could not be read is one of the few there are: an application that is gone is not asked forever.
    mutating func partFailed(_ document: ScreenDocument, sweep: UUID?) {
        guard entries[document]?.query.sweep == sweep else { return }
        entries[document]?.parts += 1
    }

    mutating func removeAll() {
        for entry in entries.values { entry.first.cancel() }
        entries.removeAll()
        order.removeAll()
    }
}

enum PageInstructionReading {
    /// The query for the reading: the same application as the snapshot, every element whatever its frame,
    /// far past the planner's bound.
    static func query(for app: AppRef, base: AccessibilityQuery) -> AccessibilityQuery {
        var query = base
        query.app = app
        query.record = .nothing
        query.sweep = UUID()
        return query
    }

    /// The assessment of a full reading, without Lumiere' own interface.
    static func assess(
        _ snapshot: AccessibilitySnapshot,
        ownProcessID: Int32?,
        ownBundleIdentifiers: Set<String>
    ) -> ScreenInstructionAssessment {
        var readable = snapshot
        readable.elements.removeAll { element in
            ObservationMetadataExtractor.isOwnLumiere(
                owner: element.app ?? snapshot.app,
                ownProcessID: ownProcessID,
                ownBundleIdentifiers: ownBundleIdentifiers
            )
        }
        return ScreenInstructionDetector.assess(snapshot: readable)
    }
}
