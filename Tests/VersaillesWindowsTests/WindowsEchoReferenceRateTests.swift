import Foundation
import Testing
import VersaillesCore
@testable import VersaillesWindows

@Suite("Windows echo reference clock")
struct WindowsEchoReferenceRateTests {
    @Test func resamplingRetainsPhaseAcrossOddChunks() {
        let samples: [Float] = [0.1, 0.3, -0.5, 0.7, -0.8, 0.9]
        var whole = WindowsEchoReferenceResampler()
        var split = WindowsEchoReferenceResampler()
        let expected = whole.convert(samples, from: 24_000, to: 16_000)
        let actual = split.convert(Array(samples.prefix(1)), from: 24_000, to: 16_000)
            + split.convert(Array(samples.dropFirst(1).prefix(2)), from: 24_000, to: 16_000)
            + split.convert(Array(samples.suffix(3)), from: 24_000, to: 16_000)
        #expect(expected.count == 4)
        #expect(actual == expected)
    }

    @Test func twentyFourKilohertzPlaybackUsesTheMicrophoneClockAndResetClearsPhase() {
        let aec = WindowsEchoCanceller()
        let format = AudioFormat(sampleRate: 24_000, channelCount: 1, encoding: .pcmInt16)
        func chunk(_ count: Int) -> AudioChunk {
            AudioChunk(format: format, data: Data(repeating: 0, count: count * 2), hostTimeNanos: 0)
        }
        aec.ingestReference(chunk(2401))
        aec.ingestReference(chunk(2399))
        #expect(aec.queuedReferenceSampleCount == 3200)
        aec.ingestReference(chunk(1)) // a partial destination frame
        aec.resetForDeviceOrSessionChange()
        aec.ingestReference(chunk(1))
        #expect(aec.queuedReferenceSampleCount == 0)
        aec.ingestReference(chunk(1))
        #expect(aec.queuedReferenceSampleCount == 1)
    }

    @Test func incompatibleMicrophoneClockPreservesOriginalAudio() {
        let aec = WindowsEchoCanceller()
        let mic = AudioChunk(
            format: AudioFormat(sampleRate: 48_000, channelCount: 2, encoding: .pcmInt16),
            data: Data([1, 2, 3, 4, 5, 6, 7, 8]), hostTimeNanos: 123
        )
        #expect(aec.process(microphoneChunk: mic).chunk == mic)
    }
}
