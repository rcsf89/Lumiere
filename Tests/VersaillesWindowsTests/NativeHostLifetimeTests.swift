import Dispatch
import Foundation
import Testing
@testable import VersaillesWindows

@Suite("Native host lifetime without a Win32 desktop")
struct NativeHostLifetimeTests {
    private final class Token: @unchecked Sendable {
        private let retired: @Sendable () -> Void
        init(_ retired: @escaping @Sendable () -> Void) { self.retired = retired }
        deinit { retired() }
    }

    @Test("An in-flight callback can close and re-enter without freeing its own handle")
    func reentrantClose() {
        let retired = DispatchSemaphore(value: 0)
        let slot = WindowsNativeLeaseSlot<Token>()
        slot.install(Token { retired.signal() })
        let accepted = slot.borrow { _ -> Bool in
            slot.close()
            #expect(!slot.isOpen)
            #expect(slot.borrow { _ in true } == nil)
            #expect(retired.wait(timeout: .now()) == .timedOut)
            return true
        }
        #expect(accepted == true)
        #expect(retired.wait(timeout: .now() + 1) == .success)
        slot.close()
        #expect(retired.wait(timeout: .now()) == .timedOut)
    }

    @Test("Closing does not wait on a borrowed native operation, and does not reopen")
    func overlappingClose() {
        let slot = WindowsNativeLeaseSlot<Token>()
        let borrowed = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        let retired = DispatchSemaphore(value: 0), ended = DispatchSemaphore(value: 0)
        slot.install(Token { retired.signal() })
        DispatchQueue.global().async {
            _ = slot.borrow { _ in
                borrowed.signal()
                _ = release.wait(timeout: .now() + 3)
            }
            ended.signal()
        }
        defer { release.signal() }
        #expect(borrowed.wait(timeout: .now() + 2) == .success)
        slot.close()
        #expect(!slot.isOpen)
        #expect(retired.wait(timeout: .now()) == .timedOut)
        slot.install(Token {})
        #expect(slot.borrow { _ in true } == nil)
        release.signal()
        #expect(ended.wait(timeout: .now() + 2) == .success)
        #expect(retired.wait(timeout: .now() + 1) == .success)
    }
}
