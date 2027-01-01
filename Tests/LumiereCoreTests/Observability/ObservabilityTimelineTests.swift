import Foundation
import Testing
@testable import LumiereCore

@Suite("ObservabilityTimeline")
struct ObservabilityTimelineTests {
    @Test("Ring buffer evicts oldest, counts drops, sequences keep rising")
    func ringBufferCap() {
        var buffer = TimelineBuffer(capacity: 3)
        for i in 0..<5 {
            buffer.append(kind: .note, label: "e\(i)", monotonicNanos: UInt64(i * 10))
        }
        #expect(buffer.count == 3)
        #expect(buffer.droppedCount == 2)
        #expect(buffer.events.map(\.sequence) == [2, 3, 4])
        #expect(buffer.events.map(\.label) == ["e2", "e3", "e4"])
    }

    @Test("Monotonic timestamps never go backwards")
    func monotonicClamp() {
        var buffer = TimelineBuffer()
        buffer.append(kind: .note, label: "a", monotonicNanos: 100)
        buffer.append(kind: .note, label: "b", monotonicNanos: 50)
        buffer.append(kind: .note, label: "c", monotonicNanos: 100)
        #expect(buffer.events.map(\.monotonicNanos) == [100, 100, 100])
        #expect(buffer.retainedSpanSeconds == 0)
    }

    @Test("Sensitive fields and secrets in values are redacted before storage")
    func redaction() {
        var buffer = TimelineBuffer()
        let event = buffer.append(
            kind: .stepFinished, label: "token=supersecretvalue",
            fields: [
                "api_key": "sk-live-1234567890",
                "password": "hunter2",
                "note": "Bearer abcdefghijklmnop",
                "url": "https://example.invalid/private?x=1",
                "origin": "planner",
            ], monotonicNanos: 1)
        #expect(event.fields["api_key"] == "<redacted>")
        #expect(event.fields["password"] == "<redacted>")
        #expect(event.fields["origin"] == "planner")
        let all = ([event.label] + Array(event.fields.values)).joined(separator: " ")
        #expect(!all.contains("supersecretvalue"))
        #expect(!all.contains("sk-live"))
        #expect(!all.contains("hunter2"))
        #expect(!all.contains("abcdefghijklmnop"))
        #expect(!all.contains("example.invalid"))
    }

    @Test("Labels and fields are size-capped deterministically")
    func caps() {
        var buffer = TimelineBuffer()
        var fields: [String: String] = [:]
        for i in 0..<40 { fields["k\(i)"] = String(repeating: "v", count: 500) }
        let event = buffer.append(
            kind: .note, label: String(repeating: "x", count: 500),
            fields: fields, monotonicNanos: 1)
        #expect(event.label.count == TimelineRedaction.maxLabelCharacters + 1)
        #expect(event.fields.count == TimelineRedaction.maxFields)
        #expect(event.fields.values.allSatisfy { $0.count == TimelineRedaction.maxValueCharacters + 1 })
    }

    @Test("JSON export round-trips with drop count and stable kinds")
    func exportJSON() throws {
        var buffer = TimelineBuffer(capacity: 2)
        for i in 0..<3 {
            buffer.append(kind: .stepFinished, label: "s\(i)",
                          fields: ["origin": "planner"], monotonicNanos: UInt64(i))
        }
        let data = try buffer.exportJSON()
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("\"droppedCount\" : 1"))
        #expect(text.contains("step.finished"))
        struct Export: Decodable {
            var version: Int
            var droppedCount: UInt64
            var events: [TimelineEvent]
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(Export.self, from: data)
        #expect(decoded.version == 1)
        #expect(decoded.events.map(\.sequence) == [1, 2])
    }

    @Test("Free-text credential assignments are masked whole, label, key and value")
    func credentialAssignmentMasking() {
        var buffer = TimelineBuffer()
        let event = buffer.append(
            kind: .note, label: "a senha é cavalo correcto bateria",
            fields: [
                "note": "password: hunter2 extra words here",
                "password=hunter2": "x",
                "origin": "planner",
            ], monotonicNanos: 1)
        let all = ([event.label] + Array(event.fields.keys)
                   + Array(event.fields.values)).joined(separator: " ")
        #expect(!all.contains("cavalo"))
        #expect(!all.contains("hunter2"))
        #expect(!all.contains("extra words"))
        #expect(event.fields["origin"] == "planner")
    }

    @Test("Clear drops events but sequence, drops and monotonic floor survive")
    func clearKeepsLifetimeCounters() {
        var buffer = TimelineBuffer(capacity: 2)
        for i in 0..<3 {
            buffer.append(kind: .note, label: "e\(i)", monotonicNanos: UInt64(100 + i))
        }
        #expect(buffer.droppedCount == 1)
        buffer.clear()
        #expect(buffer.isEmpty && buffer.droppedCount == 1)
        // A backwards clock after clear still cannot go below the
        // pre-clear floor, and the sequence does not restart at 0.
        let after = buffer.append(kind: .note, label: "after", monotonicNanos: 1)
        #expect(after.sequence == 3)
        #expect(after.monotonicNanos == 102)
    }

    @Test("AgentEvent transcript mapping keeps partial vs final")
    func transcriptMapping() {
        let partial = Transcript(id: UUID(), text: "olá", isFinal: false,
                                 locale: "pt-PT", startedAt: .distantPast,
                                 updatedAt: .distantPast, providerID: "test")
        let final = Transcript(id: UUID(), text: "olá", isFinal: true,
                               locale: "pt-PT", startedAt: .distantPast,
                               updatedAt: .distantPast, providerID: "test")
        #expect(TimelineEventKind(agentEvent: .transcript(partial)) == .transcriptPartial)
        #expect(TimelineEventKind(agentEvent: .transcript(final)) == .transcriptFinal)
    }

    @Test("Recorder stamps injected monotonic clock; clear drops events")
    func recorder() async throws {
        let ticks = ManagedBuffer<UInt64>(100)
        let recorder = TimelineRecorder(capacity: 10, monotonicNanos: { ticks.next() })
        await recorder.record(.sessionStarted, label: "start")
        await recorder.record(.failure, label: "boom", fields: ["token": "abc"])
        let snapshot = await recorder.snapshot()
        #expect(snapshot.map(\.monotonicNanos) == [100, 200])
        #expect(snapshot[1].fields["token"] == "<redacted>")
        #expect(try await recorder.exportJSON().count > 0)
        await recorder.clear()
        #expect(await recorder.snapshot().isEmpty)
    }

    @Test("Journal records redacted step events on its timeline")
    func journalIntegration() async throws {
        let journal = ActionJournal()
        let step = ActionStep(id: UUID(), action: .typeText(text: "segredo do utilizador", into: nil), origin: .planner)
        _ = await journal.record(step: step, outcome: .success, duration: .milliseconds(5))
        let events = await journal.timelineEvents()
        #expect(events.count == 1)
        #expect(events[0].kind == .stepFinished)
        #expect(events[0].fields["origin"] == "planner")
        #expect(!events[0].label.contains("segredo"))
        let exported = String(decoding: try await journal.timelineExportJSON(), as: UTF8.self)
        #expect(!exported.contains("segredo"))
        await journal.clear()
        #expect(await journal.timelineEvents().isEmpty)
    }
}

/// Tiny thread-safe counter for injected clocks in tests.
private final class ManagedBuffer<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: UInt64
    init(_ start: UInt64) { value = start }
    func next() -> UInt64 {
        lock.withLock {
            defer { value += 100 }
            return value
        }
    }
}
