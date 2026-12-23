import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
@testable import VersaillesWindows

@Suite("Input authorization: explicit host modes")
struct WindowsInputHostPolicyTests {
    @Test("Only an explicitly headless run may accept a missing host")
    func absentHost() throws {
        try WindowsInputHostPolicy.headless.validate(nativeStatus: 0)
        #expect(throws: InputDispatchRefusal.hostUnavailable) {
            try WindowsInputHostPolicy.requiresHost.validate(nativeStatus: 0)
        }
    }

    @Test("Only a run expecting its GUI may accept a native authorization")
    func presentHost() throws {
        try WindowsInputHostPolicy.requiresHost.validate(nativeStatus: 1)
        #expect(throws: InputDispatchRefusal.hostUnavailable) {
            try WindowsInputHostPolicy.headless.validate(nativeStatus: 1)
        }
    }

    @Test("Confirmation refusal, timeout, invalid response and host shutdown never authorize input")
    func closedOnUnknown() {
        for policy in [WindowsInputHostPolicy.headless, .requiresHost] {
            for status: Int32 in [2, 3, -1, 4, Int32.min, Int32.max] {
                #expect(throws: InputDispatchRefusal.hostUnavailable) {
                    try policy.validate(nativeStatus: status)
                }
            }
        }
    }
}
