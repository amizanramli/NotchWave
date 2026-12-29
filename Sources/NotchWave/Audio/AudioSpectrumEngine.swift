import AudioToolbox
import CoreAudio
import Foundation
import os

/// Captures global system audio via Core Audio Process Tap (`CATapDescription`, macOS 14.2+)
/// without Screen Recording permission or virtual audio drivers.
/// Keeps a fixed pre-allocated ring buffer so the real-time IO callback performs zero allocations.
final class AudioSpectrumEngine: @unchecked Sendable {
    enum TapStatus: Equatable {
        case stopped
        case running
        case permissionDeniedOrUnavailable(String)
    }

    private let analyzer = SpectrumAnalyzer()
    private let ringLock = OSAllocatedUnfairLock()
    private let ringCapacity = 2048
    private var ringBuffer: [Float]
    private var ringWriteIndex = 0
    private var scratchSamples = [Float](repeating: 0, count: SpectrumAnalyzer.fftSize)
    private var currentSampleRate: Double = 48_000

    private var tapID: AudioObjectID = kAudioObjectUnknown
    private var aggregateDeviceID: AudioObjectID = kAudioObjectUnknown
    private var ioProcID: AudioDeviceIOProcID?
    private let audioQueue = DispatchQueue(label: "com.local.notchwave.audio-control", qos: .utility)
    private var analysisTimer: DispatchSourceTimer?

    private(set) var status: TapStatus = .stopped
    private var lastFrameTimestamp: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()
    private var lastReportedActive = false
    /// Avoids allocating/copying time-domain slices at 30 Hz unless Oscilloscope mode is active.
    private let waveformFlagLock = OSAllocatedUnfairLock(initialState: false)
    var emitWaveformSamples: Bool {
        get { waveformFlagLock.withLock { $0 } }
        set { waveformFlagLock.withLock { $0 = newValue } }
    }

    /// Delivered on the main queue whenever spectrum bands update.
    var onSpectrumUpdate: (([Float], Float, Bool) -> Void)?
    /// Delivered on the main queue with raw time-domain mono samples (for Oscilloscope mode).
    var onWaveformUpdate: (([Float]) -> Void)?
    /// Delivered on the main queue when audio capture status changes.
    var onStatusChange: ((TapStatus) -> Void)?

    init() {
        self.ringBuffer = [Float](repeating: 0, count: 2048)
    }

    deinit {
        stop()
    }

    func start() {
        audioQueue.async { [weak self] in
            self?.startTapLocked()
        }
    }

    func stop() {
        audioQueue.sync { [weak self] in
            self?.stopTapLocked()
        }
    }

    private func updateStatus(_ newStatus: TapStatus) {
        status = newStatus
        DispatchQueue.main.async { [weak self] in
            self?.onStatusChange?(newStatus)
        }
    }

    private func startTapLocked() {
        guard tapID == kAudioObjectUnknown else { return }

        // Create a global stereo tap that captures all system audio.
        let tapDescription = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        tapDescription.uuid = UUID()
        tapDescription.name = "NotchWave System Audio Tap"
        tapDescription.isPrivate = true
        tapDescription.isMixdown = true
        tapDescription.muteBehavior = .unmuted

        var createdTapID: AudioObjectID = kAudioObjectUnknown
        let tapErr = AudioHardwareCreateProcessTap(tapDescription, &createdTapID)
        guard tapErr == kAudioHardwareNoError, createdTapID != kAudioObjectUnknown else {
            updateStatus(.permissionDeniedOrUnavailable("Audio tap error (\(tapErr))"))
            return
        }
        self.tapID = createdTapID

        // Build a private aggregate device that contains only our tap stream.
        let aggregateUID = "com.local.notchwave.tap.\(UUID().uuidString)"
        let tapDict: [String: Any] = [
            kAudioSubTapUIDKey: tapDescription.uuid.uuidString,
            kAudioSubTapDriftCompensationKey: true
        ]
        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "NotchWave Tap Device",
            kAudioAggregateDeviceUIDKey: aggregateUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [tapDict]
        ]

        var createdDeviceID: AudioObjectID = kAudioObjectUnknown
        let aggErr = AudioHardwareCreateAggregateDevice(description as CFDictionary, &createdDeviceID)
        guard aggErr == kAudioHardwareNoError, createdDeviceID != kAudioObjectUnknown else {
            AudioHardwareDestroyProcessTap(createdTapID)
            self.tapID = kAudioObjectUnknown
            updateStatus(.permissionDeniedOrUnavailable("Aggregate device error (\(aggErr))"))
            return
        }
        self.aggregateDeviceID = createdDeviceID

        // Query actual nominal sample rate (fallback 48 kHz).
        var nominalRate: Float64 = 48_000
        var rateSize = UInt32(MemoryLayout<Float64>.size)
        var rateAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(createdDeviceID, &rateAddress, 0, nil, &rateSize, &nominalRate) == kAudioHardwareNoError,
           nominalRate > 8_000 {
            self.currentSampleRate = nominalRate
        }

        // Register real-time IO proc writing into pre-allocated ring buffer.
        var createdIOProcID: AudioDeviceIOProcID?
        let procErr = AudioDeviceCreateIOProcIDWithBlock(&createdIOProcID, createdDeviceID, nil) { [weak self] _, inputData, _, _, _ in
            guard let self else { return }
            self.ingestAudioBufferList(inputData)
        }
        guard procErr == kAudioHardwareNoError, let procID = createdIOProcID else {
            teardownHardwareObjects()
            updateStatus(.permissionDeniedOrUnavailable("IOProc error (\(procErr))"))
            return
        }
        self.ioProcID = procID

        let startErr = AudioDeviceStart(createdDeviceID, procID)
        guard startErr == kAudioHardwareNoError else {
            teardownHardwareObjects()
            updateStatus(.permissionDeniedOrUnavailable("Audio start error (\(startErr))"))
            return
        }

        lastFrameTimestamp = CFAbsoluteTimeGetCurrent()
        startAnalysisTimer()
        updateStatus(.running)
    }

    private func stopTapLocked() {
        analysisTimer?.cancel()
        analysisTimer = nil
        teardownHardwareObjects()
        analyzer.reset()
        lastReportedActive = false
        updateStatus(.stopped)
    }

    private func teardownHardwareObjects() {
        if aggregateDeviceID != kAudioObjectUnknown {
            if let procID = ioProcID {
                AudioDeviceStop(aggregateDeviceID, procID)
                AudioDeviceDestroyIOProcID(aggregateDeviceID, procID)
                ioProcID = nil
            }
            AudioHardwareDestroyAggregateDevice(aggregateDeviceID)
            aggregateDeviceID = kAudioObjectUnknown
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = kAudioObjectUnknown
        }
    }

    /// Real-time safe mono mixdown into fixed ring buffer.
    private func ingestAudioBufferList(_ bufferListPtr: UnsafePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: bufferListPtr))
        guard let first = buffers.first, first.mData != nil, first.mDataByteSize > 0 else { return }

        let channelCount = max(1, Int(first.mNumberChannels))
        let floatPtr = first.mData!.assumingMemoryBound(to: Float.self)
        let totalFloats = Int(first.mDataByteSize) / MemoryLayout<Float>.size
        let frameCount = totalFloats / channelCount
        guard frameCount > 0 else { return }

        let invChannels = 1.0 / Float(channelCount)

        ringLock.lock()
        var idx = ringWriteIndex
        if buffers.count == 1 && channelCount > 1 {
            // Interleaved multi-channel buffer.
            for frame in 0..<frameCount {
                var sum: Float = 0
                let base = frame * channelCount
                for ch in 0..<channelCount {
                    sum += floatPtr[base + ch]
                }
                ringBuffer[idx] = sum * invChannels
                idx += 1
                if idx >= ringCapacity { idx = 0 }
            }
        } else if buffers.count > 1 {
            // Non-interleaved buffers.
            let numBufs = buffers.count
            let invBufs = 1.0 / Float(numBufs)
            for frame in 0..<frameCount {
                var sum: Float = 0
                for b in 0..<numBufs {
                    if let data = buffers[b].mData {
                        sum += data.assumingMemoryBound(to: Float.self)[frame]
                    }
                }
                ringBuffer[idx] = sum * invBufs
                idx += 1
                if idx >= ringCapacity { idx = 0 }
            }
        } else {
            // Mono buffer.
            for frame in 0..<frameCount {
                ringBuffer[idx] = floatPtr[frame]
                idx += 1
                if idx >= ringCapacity { idx = 0 }
            }
        }
        ringWriteIndex = idx
        ringLock.unlock()
    }

    private func startAnalysisTimer() {
        analysisTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: audioQueue)
        // 30 Hz FFT analysis is plenty responsive for smooth 60 FPS interpolated waves
        // while keeping CPU ultra-low.
        timer.schedule(deadline: .now(), repeating: .milliseconds(33), leeway: .milliseconds(4))
        timer.setEventHandler { [weak self] in
            self?.tickAnalysis()
        }
        timer.resume()
        analysisTimer = timer
    }

    private func tickAnalysis() {
        let now = CFAbsoluteTimeGetCurrent()
        let dt = min(0.25, max(0.001, now - lastFrameTimestamp))
        lastFrameTimestamp = now

        let count = SpectrumAnalyzer.fftSize
        ringLock.lock()
        var readIdx = ringWriteIndex - count
        if readIdx < 0 { readIdx += ringCapacity }
        for i in 0..<count {
            scratchSamples[i] = ringBuffer[readIdx]
            readIdx += 1
            if readIdx >= ringCapacity { readIdx = 0 }
        }
        ringLock.unlock()

        let bands = analyzer.analyze(samples: scratchSamples, sampleRate: currentSampleRate, deltaTime: dt)
        let active = analyzer.isActive
        let rms = analyzer.rmsLevel

        // When completely idle & already reported inactive, skip main-thread dispatch!
        if !active && !lastReportedActive {
            return
        }
        lastReportedActive = active

        // Copy raw time-domain window only while active AND in Oscilloscope mode.
        let rawSlice = (active && emitWaveformSamples) ? Array(scratchSamples) : []

        DispatchQueue.main.async { [weak self] in
            self?.onSpectrumUpdate?(bands, rms, active)
            if !rawSlice.isEmpty {
                self?.onWaveformUpdate?(rawSlice)
            }
        }
    }
}
