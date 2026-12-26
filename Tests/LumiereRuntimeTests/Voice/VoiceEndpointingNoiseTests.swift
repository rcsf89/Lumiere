import Foundation
import Testing
import LumiereCore
import LumiereRuntime

@Suite("VoiceEndpointingDetector deterministic noise scenarios")
struct VoiceEndpointingNoiseTests {
    private let format = AudioFormat(sampleRate: 16_000, channelCount: 1, encoding: .pcmInt16)

    @Test(arguments: [20, 100, 400])
    func whiteAndPinkNoiseAloneDoNotStartWithTheDefaultConfiguration(chunkMillis: Int) {
        for kind in NoiseKind.allCases {
            var detector = VoiceEndpointingDetector()
            let chunks = makeChunks(kind: kind, seed: 11, chunkMillis: chunkMillis, speech: nil, rising: false)
            #expect(events(from: chunks, to: &detector).isEmpty, "\(kind), \(chunkMillis) ms")
        }
    }

    @Test(arguments: [20, 100, 400])
    func lowSpeechInQuietRoomStillStartsAndEnds(chunkMillis: Int) {
        for adaptive in [false, true] {
            var detector = VoiceEndpointingDetector(
                configuration: VoiceEndpointingConfiguration(adaptiveNoiseFloorEnabled: adaptive)
            )
            let speech = Tone(startMillis: 300, durationMillis: 400, rms: 0.025)
            let chunks = makeChunks(
                kind: .white,
                seed: 12,
                chunkMillis: chunkMillis,
                speech: speech,
                rising: false,
                noiseRMS: 0.001
            )
            let events = events(from: chunks, to: &detector)
            #expect(events.contains(where: isSpeechStart), "adaptive \(adaptive), \(chunkMillis) ms")
            #expect(events.contains(where: isEndpoint), "adaptive \(adaptive), \(chunkMillis) ms")
        }
    }

    @Test(arguments: [20, 100, 400])
    func noiseRisingMidStreamDoesNotStartSpeech(chunkMillis: Int) {
        for kind in NoiseKind.allCases {
            var detector = VoiceEndpointingDetector()
            let chunks = makeChunks(
                kind: kind,
                seed: 13,
                chunkMillis: chunkMillis,
                speech: nil,
                rising: true,
                noiseRMS: 0.001
            )
            #expect(events(from: chunks, to: &detector).isEmpty, "\(kind), \(chunkMillis) ms")
        }
    }

    @Test func sustainedNoiseEndsAfterSpeechOnlyWithAdaptationEnabled() {
        let speech = Tone(startMillis: 300, durationMillis: 400, rms: 0.25)
        let chunks = makeChunks(
            kind: .white,
            seed: 14,
            chunkMillis: 20,
            speech: speech,
            rising: false,
            noiseRMS: 0.025
        )
        var adaptive = VoiceEndpointingDetector()
        var fixed = VoiceEndpointingDetector(
            configuration: VoiceEndpointingConfiguration(adaptiveNoiseFloorEnabled: false)
        )
        let adaptiveEvents = events(from: chunks, to: &adaptive)
        let fixedEvents = events(from: chunks, to: &fixed)
        #expect(adaptiveEvents.contains(where: isSpeechStart))
        #expect(adaptiveEvents.contains(where: isEndpoint))
        #expect(fixedEvents.contains(where: isSpeechStart))
        #expect(fixedEvents.contains(where: isEndpoint) == false)
    }

    /// Replay the same generated PCM with both real VAD policies. This measures
    /// decision delay on the audio timeline, not CPU speed, ASR accuracy or
    /// neural VAD performance. Chunk timestamp is when the decision is available;
    /// the start event payload itself is backdated and is not the latency.
    @Test(arguments: [20, 100])
    func comparativeDecisionLatencyOnSyntheticTimeline(chunkMillis: Int) throws {
        let chunks = makeChunks(kind: .white, seed: 31, chunkMillis: chunkMillis,
                                speech: Tone(startMillis: 400, durationMillis: 600, rms: 0.25),
                                rising: false, noiseRMS: 0.001)
        var latencies: [(Int, Int)] = []
        for adaptive in [false, true] {
            var detector = VoiceEndpointingDetector(configuration: .init(adaptiveNoiseFloorEnabled: adaptive))
            var starts: [Int] = [], ends: [Int] = []
            for chunk in chunks {
                guard let event = detector.ingest(chunk) else { continue }
                let decisionMs = Int(chunk.hostTimeNanos / 1_000_000)
                switch event {
                case .userSpeechStarted: starts.append(decisionMs - 400)
                case .endpointReached: ends.append(decisionMs - 1_000)
                }
            }
            #expect(starts.count == 1 && ends.count == 1)
            let start = try #require(starts.first), end = try #require(ends.first)
            #expect((140...(170 + chunkMillis)).contains(start))
            #expect((680...(720 + chunkMillis)).contains(end))
            latencies.append((start, end))
        }
        #expect(abs(latencies[0].0 - latencies[1].0) <= chunkMillis)
        #expect(abs(latencies[0].1 - latencies[1].1) <= chunkMillis)
    }

    private func events(
        from chunks: [AudioChunk],
        to detector: inout VoiceEndpointingDetector
    ) -> [VoiceActivityEvent] {
        chunks.compactMap { detector.ingest($0) }
    }

    private func isSpeechStart(_ event: VoiceActivityEvent) -> Bool {
        if case .userSpeechStarted = event { true } else { false }
    }

    private func isEndpoint(_ event: VoiceActivityEvent) -> Bool {
        if case .endpointReached = event { true } else { false }
    }

    private enum NoiseKind: CaseIterable {
        case white
        case pink
    }

    private struct Tone {
        let startMillis: Int
        let durationMillis: Int
        let rms: Float
    }

    private func makeChunks(
        kind: NoiseKind,
        seed: UInt64,
        chunkMillis: Int,
        speech: Tone?,
        rising: Bool,
        noiseRMS: Float = 0.005
    ) -> [AudioChunk] {
        let rate = Int(format.sampleRate)
        let totalFrames = rate * 3
        var random = Random(seed: seed)
        var pink = PinkFilter()
        var raw: [Float] = []
        raw.reserveCapacity(totalFrames)
        for _ in 0..<totalFrames {
            let white = Float(random.nextBipolar())
            raw.append(kind == .white ? white : pink.next(white))
        }
        var samples = raw
        if rising {
            for index in samples.indices {
                let progress = Float(index) / Float(samples.count - 1)
                samples[index] *= 1 + 3 * progress
            }
        }
        let noiseScale = noiseRMS / rms(samples)
        samples = samples.map { $0 * noiseScale }
        if let speech {
            let start = speech.startMillis * rate / 1_000
            let count = speech.durationMillis * rate / 1_000
            var toneSamples: [Float] = []
            toneSamples.reserveCapacity(count)
            for index in start..<(start + count) {
                let time = Double(index - start) / Double(rate)
                let envelope = min(1, Double(index - start) / 240, Double(start + count - 1 - index) / 240)
                let tone = sin(2 * Double.pi * 140 * time) + 0.35 * sin(2 * Double.pi * 280 * time)
                toneSamples.append(Float(envelope * tone))
            }
            let toneScale = speech.rms / rms(toneSamples)
            for (offset, sample) in toneSamples.enumerated() {
                samples[start + offset] += sample * toneScale
            }
        }
        let framesPerChunk = chunkMillis * rate / 1_000
        return stride(from: 0, to: samples.count, by: framesPerChunk).map { start in
            let end = min(start + framesPerChunk, samples.count)
            var data = Data(capacity: (end - start) * 2)
            for sample in samples[start..<end] {
                var value = Int16((max(-1, min(1, sample)) * 32_767).rounded()).littleEndian
                data.append(Data(bytes: &value, count: 2))
            }
            return AudioChunk(
                format: format,
                data: data,
                hostTimeNanos: UInt64(end) * 1_000_000_000 / UInt64(rate)
            )
        }
    }

    private func rms(_ samples: [Float]) -> Float {
        let sum = samples.reduce(0.0) { $0 + Double($1 * $1) }
        return Float(sqrt(sum / Double(samples.count)))
    }
}

private struct Random {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func nextBipolar() -> Double {
        state ^= state >> 12
        state ^= state << 25
        state ^= state >> 27
        let value = state &* 2_685_821_657_736_338_717
        return Double(value >> 40) / 16_777_216.0 * 2 - 1
    }
}

private struct PinkFilter {
    private var b0 = 0.0
    private var b1 = 0.0
    private var b2 = 0.0
    private var b3 = 0.0
    private var b4 = 0.0
    private var b5 = 0.0
    private var b6 = 0.0

    mutating func next(_ white: Float) -> Float {
        let input = Double(white)
        b0 = 0.99886 * b0 + input * 0.0555179
        b1 = 0.99332 * b1 + input * 0.0750759
        b2 = 0.96900 * b2 + input * 0.1538520
        b3 = 0.86650 * b3 + input * 0.3104856
        b4 = 0.55000 * b4 + input * 0.5329522
        b5 = -0.7616 * b5 - input * 0.0168980
        let output = b0 + b1 + b2 + b3 + b4 + b5 + b6 + input * 0.5362
        b6 = input * 0.115926
        return Float(output * 0.11)
    }
}
