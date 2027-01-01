import Foundation
import Testing
import LumierePlatform

@Suite("Native encoded image ownership (invented bytes, no capture or WIC)")
struct NativeEncodedImageBytesTests {
    private final class Releases: @unchecked Sendable {
        private let lock = NSLock()
        private var addresses: [UInt] = []

        func release(_ pointer: UnsafeMutableRawPointer) {
            let address = UInt(bitPattern: pointer)
            lock.lock()
            let alreadyReleased = addresses.contains(address)
            addresses.append(address)
            lock.unlock()
            // Record duplicate releases without deliberately crashing the test.
            if !alreadyReleased { pointer.deallocate() }
        }

        func snapshot() -> [UInt] {
            lock.lock()
            defer { lock.unlock() }
            return addresses
        }
    }

    private func allocation(_ bytes: [UInt8]) -> UnsafeMutablePointer<UInt8> {
        precondition(!bytes.isEmpty)
        let raw = UnsafeMutableRawPointer.allocate(byteCount: bytes.count, alignment: 16)
        bytes.withUnsafeBytes { raw.copyMemory(from: $0.baseAddress!, byteCount: bytes.count) }
        return raw.assumingMemoryBound(to: UInt8.self)
    }

    private func payload(_ size: Int) -> [UInt8] {
        (0..<size).map { UInt8(truncatingIfNeeded: (($0 &* 131) ^ ($0 >> 5)) &+ 37) }
    }

    @Test(arguments: [1, 7, 14, 15, 16, 31, 256, 4097, 65_535, 262_145])
    func preservesExactLengthBytesCopiesAndOneRelease(size: Int) throws {
        let releases = Releases()
        let expected = payload(size)
        // The extra 97 bytes model stream padding; none may appear in Data.
        var slot: UnsafeMutablePointer<UInt8>? = allocation(expected + Array(repeating: 0xD4, count: 97))
        let original = UInt(bitPattern: slot!)
        try checkOwnership(&slot, expected, releases)
        #expect(slot == nil)
        #expect(releases.snapshot() == [original])
    }

    @inline(never)
    private func checkOwnership(_ slot: inout UnsafeMutablePointer<UInt8>?, _ expected: [UInt8],
                                _ releases: Releases) throws {
        let result = try #require(NativeEncodedImageBytes.take(status: 0, buffer: &slot, count: expected.count,
                                                               release: releases.release))
        #expect(slot == nil)
        #expect(NativeEncodedImageBytes.take(status: 0, buffer: &slot, count: expected.count,
                                             release: releases.release) == nil)
        #expect(result == Data(expected))
        let alias = result
        var changed = result
        changed[changed.startIndex] ^= 0xFF
        #expect(alias == Data(expected))
        #expect(changed != alias)
        #expect(Array(alias.suffix(min(5, expected.count))) == Array(expected.suffix(5)))
        withExtendedLifetime((result, alias, changed)) {}
    }

    @Test("The Swift ceiling stays aligned with the native producer fixture")
    func outputCeiling() {
        #expect(NativeEncodedImageBytes.maximumCount == 512 * 1_024 * 1_024)
    }

    @Test("A slice can outlive the original value, with no trailing padding or second release")
    func retainedSliceStaysValid() throws {
        let releases = Releases()
        let address = try checkRetainedSlice(releases)
        #expect(releases.snapshot() == [address])
    }

    @inline(never)
    private func checkRetainedSlice(_ releases: Releases) throws -> UInt {
        let (slice, address) = try makeSlice(releases)
        #expect(Array(slice) == Array(payload(513)[39..<397]))
        return address
    }

    @inline(never)
    private func makeSlice(_ releases: Releases) throws -> (Data, UInt) {
        let bytes = payload(513)
        var slot: UnsafeMutablePointer<UInt8>? = allocation(bytes + [0xA5, 0xA6, 0xA7])
        let address = UInt(bitPattern: slot!)
        let data = try #require(NativeEncodedImageBytes.take(status: 0, buffer: &slot, count: bytes.count,
                                                            release: releases.release))
        return (data[39..<397], address)
    }

    @Test(arguments: [-1, 0, 1, 13, Int.max], [Int32(-1), 1, 2])
    func nativeFailureConsumesAnyPointerWithoutReading(count: Int, status: Int32) {
        let releases = Releases()
        var slot: UnsafeMutablePointer<UInt8>? = allocation([0xC5])
        let original = UInt(bitPattern: slot!)
        #expect(NativeEncodedImageBytes.take(status: status, buffer: &slot, count: count,
                                            release: releases.release) == nil)
        #expect(slot == nil)
        #expect(releases.snapshot() == [original])
    }

    @Test(arguments: [Int.min, -1, 0, NativeEncodedImageBytes.maximumCount + 1, Int.max])
    func invalidSuccessSizeConsumesAnyPointerWithoutReading(count: Int) {
        let releases = Releases()
        var slot: UnsafeMutablePointer<UInt8>? = allocation([0xAD])
        let original = UInt(bitPattern: slot!)
        #expect(NativeEncodedImageBytes.take(status: 0, buffer: &slot, count: count,
                                            release: releases.release) == nil)
        #expect(slot == nil)
        #expect(releases.snapshot() == [original])
    }

    @Test(arguments: [-1, 0, 17, NativeEncodedImageBytes.maximumCount, Int.max])
    func nilCannotBeAdoptedOrReleased(count: Int) {
        let releases = Releases()
        var slot: UnsafeMutablePointer<UInt8>?
        for status: Int32 in [0, 1, 2] {
            #expect(NativeEncodedImageBytes.take(status: status, buffer: &slot, count: count,
                                                release: releases.release) == nil)
        }
        #expect(releases.snapshot().isEmpty)
    }

    @Test("Dropping an encoded candidate at a later guard releases its allocation")
    func releasesWhenDiscardedAfterEncoding() {
        let releases = Releases()
        var slot: UnsafeMutablePointer<UInt8>? = allocation(payload(2_049))
        let original = UInt(bitPattern: slot!)
        #expect(throws: CancellationError.self) {
            try discard(&slot, releases)
        }
        #expect(slot == nil)
        #expect(releases.snapshot() == [original])
    }

    @inline(never)
    private func discard(_ slot: inout UnsafeMutablePointer<UInt8>?, _ releases: Releases) throws {
        let result = try #require(NativeEncodedImageBytes.take(status: 0, buffer: &slot, count: 2_049,
                                                               release: releases.release))
        try withExtendedLifetime(result) { throw CancellationError() }
    }
    @Test("An actual cancelled consumer can discard its Sendable Data without reading it")
    func cancelledConsumerDoesNotRetainTheAllocation() async throws {
        let releases = Releases()
        let original = try await cancelAfterConsumerStarts(releases)
        #expect(releases.snapshot() == [original])
    }

    private func adoptBeforeTask(_ releases: Releases) throws -> (Data, UInt) {
        var slot: UnsafeMutablePointer<UInt8>? = allocation(payload(8_191))
        let original = UInt(bitPattern: slot!)
        let data = try #require(NativeEncodedImageBytes.take(status: 0, buffer: &slot, count: 8_191,
                                                            release: releases.release))
        #expect(slot == nil)
        return (data, original)
    }

    @inline(never)
    private func cancelAfterConsumerStarts(_ releases: Releases) async throws -> UInt {
        let (data, address) = try adoptBeforeTask(releases)
        let ready = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let gate = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let worker = Task.detached { () -> Bool in
            defer { withExtendedLifetime(data) {} }
            ready.continuation.yield(())
            ready.continuation.finish()
            var wait = gate.stream.makeAsyncIterator()
            _ = await wait.next()
            // No payload read or publication on the cancelled path.
            guard !Task.isCancelled else { return false }
            return !data.isEmpty
        }
        var started = ready.stream.makeAsyncIterator()
        _ = await started.next()
        worker.cancel()
        gate.continuation.finish()
        let published = await worker.value
        #expect(!published)
        return address
    }

}
