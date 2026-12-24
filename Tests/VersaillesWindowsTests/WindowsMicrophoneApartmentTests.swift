import CWinNative
import Foundation
import Testing
import WinSDK

@Suite("Lumiere microphone endpoint lookup")
struct WindowsMicrophoneApartmentTests {
    /// Does not open or record from a microphone. No device is required.
    private func answer(_ mode: DWORD?) async -> Int32 {
        await withCheckedContinuation { result in
            Thread {
                let initialized = mode.map { CoInitializeEx(nil, $0) }
                let answer = versailles_win_has_microphone()
                if let initialized, initialized >= 0 { CoUninitialize() }
                result.resume(returning: answer)
            }.start()
        }
    }

    @Test func endpointLookupAgreesAcrossFreshMTAAndSTAThreads() async {
        let fresh = await answer(nil)
        let mta = await answer(DWORD(COINIT_MULTITHREADED.rawValue))
        let sta = await answer(DWORD(COINIT_APARTMENTTHREADED.rawValue))
        #expect(fresh == mta)
        #expect(fresh == sta)
    }
}
