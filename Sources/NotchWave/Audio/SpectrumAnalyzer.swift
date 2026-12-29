import Accelerate
import Foundation

/// Pure, allocation-free 5-band FFT spectrum analyzer with attack/decay smoothing,
/// adaptive gain control, and silence hysteresis.
public final class SpectrumAnalyzer: @unchecked Sendable {
    public static let fftSize = 512
    public static let bandCount = 5

    /// Frequency boundaries (Hz) for the 5 visual waveform layers:
    /// sub-bass, bass/low-mid, mid, upper-mid, treble.
    public static let bandRangesHz: [(Double, Double)] = [
        (20, 95),
        (95, 280),
        (280, 1_100),
        (1_100, 4_200),
        (4_200, 14_000)
    ]

    private let halfSize = fftSize / 2
    private let log2n = vDSP_Length(9) // 2^9 = 512
    private var fftSetup: FFTSetup?

    private var window = [Float](repeating: 0, count: fftSize)
    private var windowedSamples = [Float](repeating: 0, count: fftSize)
    private var realPart = [Float](repeating: 0, count: fftSize / 2)
    private var imagPart = [Float](repeating: 0, count: fftSize / 2)
    private var magnitudes = [Float](repeating: 0, count: fftSize / 2)

    private var smoothedBands = [Float](repeating: 0, count: bandCount)
    private var adaptivePeak: Float = 0.08
    private var silentDuration: TimeInterval = 0

    public private(set) var isActive: Bool = false
    public private(set) var rmsLevel: Float = 0

    public let attackRate: Float
    public let decayRate: Float
    public let silenceThreshold: Float
    public let silenceHoldSeconds: TimeInterval

    public init(
        attackRate: Float = 0.64,
        decayRate: Float = 0.22,
        silenceThreshold: Float = 0.0022,
        silenceHoldSeconds: TimeInterval = 1.5
    ) {
        self.attackRate = attackRate
        self.decayRate = decayRate
        self.silenceThreshold = silenceThreshold
        self.silenceHoldSeconds = silenceHoldSeconds

        self.fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))
        vDSP_hann_window(&window, vDSP_Length(Self.fftSize), Int32(vDSP_HANN_NORM))
    }

    deinit {
        if let setup = fftSetup {
            vDSP_destroy_fftsetup(setup)
        }
    }

    /// Processes exactly `fftSize` mono float samples at `sampleRate` Hz and returns
    /// 5 normalized band energies in `[0, 1]`.
    @discardableResult
    public func analyze(samples: [Float], sampleRate: Double, deltaTime: TimeInterval) -> [Float] {
        guard samples.count >= Self.fftSize, let setup = fftSetup else {
            return smoothedBands
        }

        // Compute RMS energy for silence detection & global responsiveness.
        var rms: Float = 0
        samples.withUnsafeBufferPointer { ptr in
            vDSP_rmsqv(ptr.baseAddress!, 1, &rms, vDSP_Length(Self.fftSize))
        }
        self.rmsLevel = rms

        if rms > silenceThreshold {
            silentDuration = 0
            isActive = true
        } else {
            silentDuration += max(0, deltaTime)
            if silentDuration >= silenceHoldSeconds {
                isActive = false
            }
        }

        // Apply Hann window.
        samples.withUnsafeBufferPointer { samplePtr in
            vDSP_vmul(samplePtr.baseAddress!, 1, window, 1, &windowedSamples, 1, vDSP_Length(Self.fftSize))
        }

        // Pack into split-complex format for real FFT.
        realPart.withUnsafeMutableBufferPointer { realBuf in
            imagPart.withUnsafeMutableBufferPointer { imagBuf in
                var split = DSPSplitComplex(realp: realBuf.baseAddress!, imagp: imagBuf.baseAddress!)
                windowedSamples.withUnsafeBufferPointer { srcPtr in
                    srcPtr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: halfSize) { complexPtr in
                        vDSP_ctoz(complexPtr, 2, &split, 1, vDSP_Length(halfSize))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvabs(&split, 1, &magnitudes, 1, vDSP_Length(halfSize))
            }
        }

        // Normalize FFT magnitude.
        var scale: Float = 2.0 / Float(Self.fftSize)
        vDSP_vsmul(magnitudes, 1, &scale, &magnitudes, 1, vDSP_Length(halfSize))

        let nyquist = sampleRate / 2.0
        let binHz = nyquist / Double(halfSize)

        var framePeak: Float = 0.0001
        var rawBands = [Float](repeating: 0, count: Self.bandCount)

        for bandIndex in 0..<Self.bandCount {
            let (lowHz, highHz) = Self.bandRangesHz[bandIndex]
            let startBin = max(1, Int(floor(lowHz / binHz)))
            let endBin = min(halfSize - 1, max(startBin, Int(ceil(highHz / binHz))))

            var sum: Float = 0
            var peak: Float = 0
            let count = endBin - startBin + 1
            for bin in startBin...endBin {
                let m = magnitudes[bin]
                sum += m
                if m > peak { peak = m }
            }
            let avg = sum / Float(count)
            // Blend peak & mean so melodic vocals and punchy kicks both read cleanly.
            var energy = avg * 0.55 + peak * 0.45

            // Subtle high-frequency lift since music energy rolls off above 1 kHz.
            let perceptualBoost: Float = [1.0, 1.15, 1.45, 2.0, 2.6][bandIndex]
            energy *= perceptualBoost
            rawBands[bandIndex] = energy
            if energy > framePeak { framePeak = energy }
        }

        // Adaptive peak follower tuned more aggressively so beats punch hard.
        if framePeak > adaptivePeak {
            adaptivePeak = adaptivePeak * 0.60 + framePeak * 0.40
        } else {
            adaptivePeak = max(0.025, adaptivePeak * 0.985)
        }

        let targetSilent = rms <= silenceThreshold
        for i in 0..<Self.bandCount {
            let normalized: Float
            if targetSilent {
                normalized = 0
            } else {
                let linear = min(1.0, (rawBands[i] * 1.22) / adaptivePeak)
                normalized = powf(linear, 0.62)
            }
            let rate = normalized > smoothedBands[i] ? attackRate : decayRate
            smoothedBands[i] += (normalized - smoothedBands[i]) * rate
            if smoothedBands[i] < 0.002 {
                smoothedBands[i] = 0
            }
        }

        return smoothedBands
    }

    public func reset() {
        smoothedBands = [Float](repeating: 0, count: Self.bandCount)
        adaptivePeak = 0.08
        silentDuration = 0
        isActive = false
        rmsLevel = 0
    }
}
