import Foundation
import VersaillesCore

/// Configuration for the portable Windows NLMS acoustic echo canceller (AEC).
///
/// Status: implemented in portable Swift code; pending real Windows hardware/VM
/// acoustic validation (real speaker-to-microphone delay, room impulse response,
/// and WASAPI loopback alignment).
public struct WindowsEchoCancellerConfiguration: Equatable, Sendable {
    /// Expected mono sample rate in Hz.
    public let sampleRate: Double
    /// Adaptive FIR filter length in taps (e.g. 256 taps = 16 ms at 16 kHz).
    public let filterLength: Int
    /// Normalized LMS step size (mu), clamped to 0.01...0.95.
    public let stepSize: Float
    /// Regularization constant (epsilon) preventing division by near-zero power.
    public let regularization: Float
    /// Geigel double-talk threshold: if `|mic| > threshold * refPeak`, adaptation freezes.
    public let doubleTalkThreshold: Float
    /// Divergence guard threshold: if `residualRMS > micRMS * divergenceThreshold`, weights reset.
    public let divergenceThreshold: Float
    /// Leaky-NLMS decay factor per sample (close to 1.0) to keep weights bounded.
    public let leakage: Float
    /// Minimum reference RMS required before adapting weights.
    public let minimumReferenceRMS: Float
    /// Maximum allowed magnitude for any single adaptive filter tap before forcing reset.
    public let maxWeightMagnitude: Float
    /// Maximum number of queued far-end reference samples held for asynchronous alignment.
    public let maxReferenceQueueSamples: Int

    public init(
        sampleRate: Double = 16_000,
        filterLength: Int = 256,
        stepSize: Float = 0.35,
        regularization: Float = 1e-4,
        doubleTalkThreshold: Float = 1.25,
        divergenceThreshold: Float = 2.5,
        leakage: Float = 0.9999,
        minimumReferenceRMS: Float = 1e-4,
        maxWeightMagnitude: Float = 8.0,
        maxReferenceQueueSamples: Int = 32_000
    ) {
        self.sampleRate = sampleRate.isFinite && (8_000...192_000).contains(sampleRate) && sampleRate.rounded() == sampleRate
            ? sampleRate : 16_000
        self.filterLength = min(4096, max(16, filterLength))
        self.stepSize = stepSize.isFinite ? min(0.95, max(0.01, stepSize)) : 0.35
        self.regularization = regularization.isFinite ? max(1e-7, regularization) : 1e-4
        self.doubleTalkThreshold = doubleTalkThreshold.isFinite ? max(0.5, doubleTalkThreshold) : 1.25
        self.divergenceThreshold = divergenceThreshold.isFinite ? max(1.1, divergenceThreshold) : 2.5
        self.leakage = leakage.isFinite ? min(1.0, max(0.9, leakage)) : 0.9999
        self.minimumReferenceRMS = minimumReferenceRMS.isFinite ? max(1e-6, minimumReferenceRMS) : 1e-4
        self.maxWeightMagnitude = maxWeightMagnitude.isFinite ? max(1.0, maxWeightMagnitude) : 8.0
        self.maxReferenceQueueSamples = max(self.filterLength * 4, min(192_000, maxReferenceQueueSamples))
    }
}

/// Telemetry returned for each processed microphone block.
public struct WindowsEchoCancellationReport: Equatable, Sendable {
    public let microphoneRMS: Float
    public let referenceRMS: Float
    public let residualRMS: Float
    public let estimatedEchoRMS: Float
    public let attenuationDB: Float
    public let doubleTalkDetected: Bool
    public let didResetForDivergence: Bool
    public let adaptedSamples: Int

    public init(
        microphoneRMS: Float,
        referenceRMS: Float,
        residualRMS: Float,
        estimatedEchoRMS: Float,
        attenuationDB: Float,
        doubleTalkDetected: Bool,
        didResetForDivergence: Bool,
        adaptedSamples: Int
    ) {
        self.microphoneRMS = microphoneRMS
        self.referenceRMS = referenceRMS
        self.residualRMS = residualRMS
        self.estimatedEchoRMS = estimatedEchoRMS
        self.attenuationDB = attenuationDB
        self.doubleTalkDetected = doubleTalkDetected
        self.didResetForDivergence = didResetForDivergence
        self.adaptedSamples = adaptedSamples
    }
}

/// Converts mono playback reference to the filter clock, keeping the partial
/// destination frame between chunks. Box averaging is sufficient for the
/// reference signal (never used as the audible playback or recogniser input).
struct WindowsEchoReferenceResampler {
    private var sourceRate = 0
    private var targetRate = 0
    private var filled = 0
    private var area: Double = 0

    mutating func convert(_ samples: [Float], from source: Double, to target: Double) -> [Float] {
        guard source.isFinite, target.isFinite,
              (8_000...192_000).contains(source), (8_000...192_000).contains(target),
              source.rounded() == source, target.rounded() == target else { return [] }
        let src = Int(source), dst = Int(target)
        if sourceRate != src || targetRate != dst {
            self = Self()
            sourceRate = src
            targetRate = dst
        }
        guard src != dst else { return samples }
        var result: [Float] = []
        // Use integer phase units: one input sample spans dst units, one
        // output spans src units. No per-packet rounding or duplicated seam.
        for value in samples {
            let v = value.isFinite ? Double(value) : 0
            var remaining = dst
            while remaining > 0 {
                let take = min(remaining, src - filled)
                area += v * Double(take)
                filled += take
                remaining -= take
                if filled == src {
                    result.append(Float(area / Double(src)))
                    filled = 0
                    area = 0
                }
            }
        }
        return result
    }
}

/// Portable Normalized Least-Mean-Squares (NLMS) acoustic echo canceller for Windows.
///
/// Removes correlated far-end playback (TTS/assistant audio) from microphone capture
/// using a leaky-NLMS adaptive FIR filter, Geigel + energy-ratio double-talk detection
/// to protect near-end speech, and an automatic divergence guard that resets weights
/// and falls back to clean microphone pass-through if instability occurs.
///
/// NOTE: Implemented in code only; real-device acoustic validation on a Windows host/VM
/// is still pending.
public final class WindowsEchoCanceller: @unchecked Sendable {
    public let configuration: WindowsEchoCancellerConfiguration

    private let lock = NSLock()
    private var weights: [Float]
    private var referenceRing: [Float]
    private var ringIndex: Int = 0
    private var pendingReference: [Float] = []
    private var pendingReferenceHead: Int = 0
    private var referenceResampler = WindowsEchoReferenceResampler()

    private var hangoverSamples: Int = 0
    private var totalAdaptedSamples: Int = 0
    private var smoothedEchoPower: Float = 0
    private var smoothedErrorPower: Float = 0
    private var _sessionGeneration: UInt64 = 1
    private var _divergenceResetCount: Int = 0

    public init(configuration: WindowsEchoCancellerConfiguration = .init()) {
        self.configuration = configuration
        self.weights = [Float](repeating: 0, count: configuration.filterLength)
        self.referenceRing = [Float](repeating: 0, count: configuration.filterLength)
    }

    /// Monotonically incremented each time the filter is reset for a device or session change.
    public var sessionGeneration: UInt64 {
        lock.withLock { _sessionGeneration }
    }

    /// Number of times the divergence guard has reset the adaptive weights since initialization or last manual reset.
    public var divergenceResetCount: Int {
        lock.withLock { _divergenceResetCount }
    }

    /// Current number of queued far-end reference samples awaiting microphone processing.
    public var queuedReferenceSampleCount: Int {
        lock.withLock { pendingReference.count - pendingReferenceHead }
    }

    /// Snapshot of current filter weights (intended for diagnostics and unit tests).
    public var currentWeights: [Float] {
        lock.withLock { weights }
    }

    /// Resets adaptive weights, delay line, queued reference audio, and double-talk state.
    public func reset() {
        lock.withLock {
            resetFilterLocked()
            pendingReference.removeAll(keepingCapacity: false)
            pendingReferenceHead = 0
            referenceResampler = WindowsEchoReferenceResampler()
            _divergenceResetCount = 0
            _sessionGeneration &+= 1
        }
    }

    /// Resets all acoustic state when the playback/capture device or audio session changes.
    public func resetForDeviceOrSessionChange() {
        reset()
    }

    /// Enqueues far-end playback samples (typically from `WindowsAudioOutput`) as echo reference.
    public func ingestReference(samples: [Float]) {
        guard !samples.isEmpty else { return }
        lock.withLock {
            enqueueReferenceLocked(samples)
        }
    }

    /// Enqueues a far-end playback `AudioChunk` as echo reference (converted to mono Float32).
    public func ingestReference(_ chunk: AudioChunk) {
        let mono = Self.decodeMonoFloat(from: chunk)
        guard !mono.isEmpty else { return }
        lock.withLock {
            let converted = referenceResampler.convert(mono, from: chunk.format.sampleRate, to: configuration.sampleRate)
            enqueueReferenceLocked(converted)
        }
    }

    /// Runs NLMS echo cancellation on aligned mono Float32 microphone and reference frames.
    ///
    /// If `reference` is shorter than `microphone`, missing trailing reference samples are zero-padded.
    /// Non-finite samples in either input trigger a safe reset and return silence.
    public func process(
        microphone: [Float],
        reference: [Float]
    ) -> (output: [Float], report: WindowsEchoCancellationReport) {
        lock.withLock {
            processLocked(microphone: microphone, reference: reference)
        }
    }

    /// Runs NLMS echo cancellation on a microphone `AudioChunk`.
    ///
    /// Uses `referenceChunk` if supplied; otherwise pulls aligned samples from the queued
    /// far-end reference buffer populated via `ingestReference(_:)`.
    public func process(
        microphoneChunk: AudioChunk,
        referenceChunk: AudioChunk? = nil
    ) -> (chunk: AudioChunk, report: WindowsEchoCancellationReport) {
        let micMono = Self.decodeMonoFloat(from: microphoneChunk)
        guard !micMono.isEmpty else {
            let emptyReport = WindowsEchoCancellationReport(
                microphoneRMS: 0,
                referenceRMS: 0,
                residualRMS: 0,
                estimatedEchoRMS: 0,
                attenuationDB: 0,
                doubleTalkDetected: false,
                didResetForDivergence: false,
                adaptedSamples: 0
            )
            return (microphoneChunk, emptyReport)
        }

        // The adaptive filter uses one fixed mono clock. Without a matching
        // capture format, preserve the original audio instead of filtering
        // against references at a different rate or collapsing stereo.
        guard microphoneChunk.format.sampleRate == configuration.sampleRate,
              microphoneChunk.format.channelCount == 1 else {
            let rms = Float((micMono.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(micMono.count)).squareRoot())
            return (microphoneChunk, WindowsEchoCancellationReport(
                microphoneRMS: rms, referenceRMS: 0, residualRMS: rms, estimatedEchoRMS: 0,
                attenuationDB: 0, doubleTalkDetected: false, didResetForDivergence: false, adaptedSamples: 0
            ))
        }

        let (cleanedMono, report): ([Float], WindowsEchoCancellationReport) = lock.withLock {
            let refMono: [Float]
            if let referenceChunk {
                var resampler = WindowsEchoReferenceResampler()
                refMono = resampler.convert(Self.decodeMonoFloat(from: referenceChunk),
                    from: referenceChunk.format.sampleRate, to: configuration.sampleRate)
            } else {
                refMono = dequeueReferenceLocked(count: micMono.count)
            }
            return processLocked(microphone: micMono, reference: refMono)
        }

        let encoded = Self.encode(monoSamples: cleanedMono, format: microphoneChunk.format)
        let outChunk = AudioChunk(
            format: microphoneChunk.format,
            data: encoded,
            hostTimeNanos: microphoneChunk.hostTimeNanos
        )
        return (outChunk, report)
    }

    // MARK: - Internal (lock-held)

    private func resetFilterLocked() {
        for i in weights.indices { weights[i] = 0 }
        for i in referenceRing.indices { referenceRing[i] = 0 }
        ringIndex = 0
        hangoverSamples = 0
        totalAdaptedSamples = 0
        smoothedEchoPower = 0
        smoothedErrorPower = 0
    }

    private func enqueueReferenceLocked(_ samples: [Float]) {
        // Sanitize non-finite samples so corrupted playback never poisons the filter.
        for s in samples {
            pendingReference.append(s.isFinite ? max(-1.0, min(1.0, s)) : 0)
        }
        let available = pendingReference.count - pendingReferenceHead
        if available > configuration.maxReferenceQueueSamples {
            pendingReferenceHead = pendingReference.count - configuration.maxReferenceQueueSamples
        }
        if pendingReferenceHead > 4096 && pendingReferenceHead * 2 >= pendingReference.count {
            pendingReference.removeFirst(pendingReferenceHead)
            pendingReferenceHead = 0
        }
    }

    private func dequeueReferenceLocked(count: Int) -> [Float] {
        guard count > 0 else { return [] }
        let available = pendingReference.count - pendingReferenceHead
        if available <= 0 {
            return [Float](repeating: 0, count: count)
        }
        let take = min(count, available)
        var out = [Float](repeating: 0, count: count)
        for i in 0..<take {
            out[i] = pendingReference[pendingReferenceHead + i]
        }
        pendingReferenceHead += take
        if pendingReferenceHead == pendingReference.count {
            pendingReference.removeAll(keepingCapacity: true)
            pendingReferenceHead = 0
        } else if pendingReferenceHead > 4096 && pendingReferenceHead * 2 >= pendingReference.count {
            pendingReference.removeFirst(pendingReferenceHead)
            pendingReferenceHead = 0
        }
        return out
    }

    private func processLocked(
        microphone: [Float],
        reference: [Float]
    ) -> (output: [Float], report: WindowsEchoCancellationReport) {
        let count = microphone.count
        guard count > 0 else {
            return (
                [],
                WindowsEchoCancellationReport(
                    microphoneRMS: 0,
                    referenceRMS: 0,
                    residualRMS: 0,
                    estimatedEchoRMS: 0,
                    attenuationDB: 0,
                    doubleTalkDetected: false,
                    didResetForDivergence: false,
                    adaptedSamples: 0
                )
            )
        }

        // Guard against NaN / Inf in either stream.
        for s in microphone where !s.isFinite {
            resetFilterLocked()
            _divergenceResetCount += 1
            return (
                [Float](repeating: 0, count: count),
                WindowsEchoCancellationReport(
                    microphoneRMS: 0,
                    referenceRMS: 0,
                    residualRMS: 0,
                    estimatedEchoRMS: 0,
                    attenuationDB: 0,
                    doubleTalkDetected: false,
                    didResetForDivergence: true,
                    adaptedSamples: 0
                )
            )
        }
        for s in reference where !s.isFinite {
            resetFilterLocked()
            _divergenceResetCount += 1
            return (
                [Float](repeating: 0, count: count),
                WindowsEchoCancellationReport(
                    microphoneRMS: 0,
                    referenceRMS: 0,
                    residualRMS: 0,
                    estimatedEchoRMS: 0,
                    attenuationDB: 0,
                    doubleTalkDetected: false,
                    didResetForDivergence: true,
                    adaptedSamples: 0
                )
            )
        }

        let length = configuration.filterLength
        let mu = configuration.stepSize
        let eps = configuration.regularization
        let leakage = configuration.leakage
        let minRefRMS = configuration.minimumReferenceRMS
        let dtdThreshold = configuration.doubleTalkThreshold
        let maxWeight = configuration.maxWeightMagnitude

        var output = [Float](repeating: 0, count: count)
        var micEnergy: Double = 0
        var refEnergyBlock: Double = 0
        var resEnergy: Double = 0
        var echoEnergy: Double = 0
        var anyDoubleTalk = false
        var diverged = false
        var adaptedInBlock = 0

        for n in 0..<count {
            let d = microphone[n]
            let x: Float = n < reference.count ? reference[n] : 0

            referenceRing[ringIndex] = x

            // Compute FIR echo estimate, instantaneous reference power, and Geigel peak.
            var echoEstimate: Float = 0
            var refPower: Float = 0
            var refPeak: Float = 0

            var tapIdx = ringIndex
            for k in 0..<length {
                let rk = referenceRing[tapIdx]
                echoEstimate += weights[k] * rk
                refPower += rk * rk
                let ar = abs(rk)
                if ar > refPeak { refPeak = ar }
                tapIdx = tapIdx == 0 ? (length - 1) : (tapIdx - 1)
            }

            let error = d - echoEstimate
            output[n] = error

            micEnergy += Double(d * d)
            refEnergyBlock += Double(x * x)
            resEnergy += Double(error * error)
            echoEnergy += Double(echoEstimate * echoEstimate)

            if !error.isFinite || abs(error) > 16.0 {
                diverged = true
                break
            }

            let refRMS = (refPower / Float(length)).squareRoot()
            let echoPow = echoEstimate * echoEstimate
            let errPow = error * error
            smoothedEchoPower = 0.95 * smoothedEchoPower + 0.05 * echoPow
            smoothedErrorPower = 0.95 * smoothedErrorPower + 0.05 * errPow

            if refRMS >= minRefRMS {
                // Double-talk detection:
                // 1) Geigel detector compares near-end amplitude to reference window peak.
                let geigelTrigger = abs(d) > dtdThreshold * max(refPeak, minRefRMS)
                // 2) Post-convergence energy ratio detector protects moderate near-end speech.
                let energyTrigger = totalAdaptedSamples >= length * 2
                    && smoothedEchoPower > 1e-5
                    && smoothedErrorPower > 3.5 * smoothedEchoPower
                    && abs(error) > abs(echoEstimate) * 1.5

                if geigelTrigger || energyTrigger {
                    hangoverSamples = max(hangoverSamples, length)
                }

                if hangoverSamples > 0 {
                    anyDoubleTalk = true
                    hangoverSamples -= 1
                } else {
                    let step = mu / (refPower + eps)
                    var updateIdx = ringIndex
                    for k in 0..<length {
                        let rk = referenceRing[updateIdx]
                        let updated = leakage * weights[k] + step * error * rk
                        if !updated.isFinite || abs(updated) > maxWeight {
                            diverged = true
                            break
                        }
                        weights[k] = updated
                        updateIdx = updateIdx == 0 ? (length - 1) : (updateIdx - 1)
                    }
                    if diverged { break }
                    adaptedInBlock += 1
                    totalAdaptedSamples += 1
                }
            }

            ringIndex = (ringIndex + 1 == length) ? 0 : (ringIndex + 1)
        }

        let invN = 1.0 / Double(count)
        let micRMS = Float((micEnergy * invN).squareRoot())
        let refRMS = Float((refEnergyBlock * invN).squareRoot())
        var resRMS = Float((resEnergy * invN).squareRoot())
        let echoRMS = Float((echoEnergy * invN).squareRoot())

        // Divergence guard: if residual blew up relative to microphone input, reset and pass through safely.
        if diverged || !resRMS.isFinite || (micRMS > 1e-4 && resRMS > micRMS * configuration.divergenceThreshold) {
            resetFilterLocked()
            _divergenceResetCount += 1
            output = microphone
            resRMS = micRMS
            return (
                output,
                WindowsEchoCancellationReport(
                    microphoneRMS: micRMS,
                    referenceRMS: refRMS,
                    residualRMS: resRMS,
                    estimatedEchoRMS: 0,
                    attenuationDB: 0,
                    doubleTalkDetected: anyDoubleTalk,
                    didResetForDivergence: true,
                    adaptedSamples: adaptedInBlock
                )
            )
        }

        let attenuationDB: Float
        if micRMS > 1e-5 {
            let ratio = Double(micRMS) / max(Double(resRMS), 1e-7)
            attenuationDB = Float(20.0 * Foundation.log10(ratio))
        } else {
            attenuationDB = 0
        }

        return (
            output,
            WindowsEchoCancellationReport(
                microphoneRMS: micRMS,
                referenceRMS: refRMS,
                residualRMS: resRMS,
                estimatedEchoRMS: echoRMS,
                attenuationDB: attenuationDB,
                doubleTalkDetected: anyDoubleTalk,
                didResetForDivergence: false,
                adaptedSamples: adaptedInBlock
            )
        )
    }

    // MARK: - PCM Helpers

    static func decodeMonoFloat(from chunk: AudioChunk) -> [Float] {
        let channels = max(1, chunk.format.channelCount)
        let bytes = [UInt8](chunk.data)
        switch chunk.format.encoding {
        case .pcmInt16:
            let totalSamples = bytes.count / 2
            let frames = totalSamples / channels
            guard frames > 0 else { return [] }
            var mono = [Float](repeating: 0, count: frames)
            let invChannels = 1.0 / Float(channels)
            for f in 0..<frames {
                var sum: Float = 0
                for ch in 0..<channels {
                    let idx = (f * channels + ch) * 2
                    let raw = Int16(bitPattern: UInt16(bytes[idx]) | (UInt16(bytes[idx + 1]) << 8))
                    sum += Float(raw) / 32_768.0
                }
                mono[f] = sum * invChannels
            }
            return mono

        case .pcmFloat32:
            let totalSamples = bytes.count / 4
            let frames = totalSamples / channels
            guard frames > 0 else { return [] }
            var mono = [Float](repeating: 0, count: frames)
            let invChannels = 1.0 / Float(channels)
            for f in 0..<frames {
                var sum: Float = 0
                for ch in 0..<channels {
                    let idx = (f * channels + ch) * 4
                    let bits = UInt32(bytes[idx])
                        | (UInt32(bytes[idx + 1]) << 8)
                        | (UInt32(bytes[idx + 2]) << 16)
                        | (UInt32(bytes[idx + 3]) << 24)
                    let val = Float(bitPattern: bits)
                    sum += val.isFinite ? max(-1.0, min(1.0, val)) : 0
                }
                mono[f] = sum * invChannels
            }
            return mono
        }
    }

    static func encode(monoSamples: [Float], format: AudioFormat) -> Data {
        let channels = max(1, format.channelCount)
        switch format.encoding {
        case .pcmInt16:
            var bytes = [UInt8](repeating: 0, count: monoSamples.count * channels * 2)
            var outIdx = 0
            for sample in monoSamples {
                let clamped = sample.isFinite ? max(-1.0, min(1.0, sample)) : 0
                let scaled = Int16(max(-32_768.0, min(32_767.0, (clamped * 32_767.0).rounded())))
                let u = UInt16(bitPattern: scaled)
                let lo = UInt8(truncatingIfNeeded: u)
                let hi = UInt8(truncatingIfNeeded: u >> 8)
                for _ in 0..<channels {
                    bytes[outIdx] = lo
                    bytes[outIdx + 1] = hi
                    outIdx += 2
                }
            }
            return Data(bytes)

        case .pcmFloat32:
            var bytes = [UInt8](repeating: 0, count: monoSamples.count * channels * 4)
            var outIdx = 0
            for sample in monoSamples {
                let clamped = sample.isFinite ? max(-1.0, min(1.0, sample)) : 0
                let bits = clamped.bitPattern
                let b0 = UInt8(truncatingIfNeeded: bits)
                let b1 = UInt8(truncatingIfNeeded: bits >> 8)
                let b2 = UInt8(truncatingIfNeeded: bits >> 16)
                let b3 = UInt8(truncatingIfNeeded: bits >> 24)
                for _ in 0..<channels {
                    bytes[outIdx] = b0
                    bytes[outIdx + 1] = b1
                    bytes[outIdx + 2] = b2
                    bytes[outIdx + 3] = b3
                    outIdx += 4
                }
            }
            return Data(bytes)
        }
    }
}
