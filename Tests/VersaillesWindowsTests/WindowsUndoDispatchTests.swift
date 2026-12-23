import Foundation
import Testing
import VersaillesCore
import VersaillesPlatform
@testable import VersaillesWindows

@Suite("Windows native input cannot claim a verified Undo")
struct WindowsUndoDispatchTests {
    @Test("Reject Ctrl+Z and Ctrl+Y before native host permission or key generation")
    func refusedBeforeNativeInput() throws {
        for key in ["z", "y"] {
            let combo = try KeyCombo(key: key, modifiers: [.control])
            #expect(throws: InputDispatchRefusal.unverifiedUndo) {
                try WindowsInputDriver.executeSync(.press(combo), hostPolicy: .requiresHost)
            }
        }
    }
}
