import AudioToolbox
@preconcurrency import AVFAudio
import Accelerate
import Foundation
import Synchronization

// MARK: - Ring Buffer

/// Lock-free SPSC circular buffer for real-time audio output path.
/// AIDEV-NOTE: True lock-free design — no os_unfair_lock. Uses Atomic<Int> with
/// acquire/release ordering for the head/tail indices. This eliminates priority
/// inversion risk on the real-time audio thread (the #1 cause of audio glitching).
/// Single producer (playback queue via schedule()), single consumer (VPIO render callback).
/// AIDEV-NOTE: Stores Float32 samples — macOS VPIO requires Float32 format on the output bus.
nonisolated private final class AudioRingBuffer: @unchecked Sendable {
    private let buffer: UnsafeMutablePointer<Float32>
    private let capacity: Int
    private let _head = Atomic<Int>(0)  // write position (main thread only writes)
    private let _tail = Atomic<Int>(0)  // read position (audio thread only writes)

    init(capacity: Int) {
        self.capacity = capacity
        self.buffer = .allocate(capacity: capacity)
        self.buffer.initialize(repeating: 0, count: capacity)
    }

    deinit {
        buffer.deinitialize(count: capacity)
        buffer.deallocate()
    }

    /// Write samples into the ring buffer. Returns number of frames actually written.
    /// Called from main thread only (single producer).
    @discardableResult
    func write(_ samples: UnsafePointer<Float32>, count: Int) -> Int {
        let h = _head.load(ordering: .relaxed)       // only writer reads head
        let t = _tail.load(ordering: .acquiring)      // acquire tail from reader
        let freeSpace = capacity - 1 - ((h - t + capacity) % capacity)
        let toWrite = min(count, freeSpace)
        if toWrite > 0 {
            let firstChunk = min(toWrite, capacity - h)
            memcpy(buffer.advanced(by: h), samples, firstChunk * MemoryLayout<Float32>.size)
            if toWrite > firstChunk {
                memcpy(buffer, samples.advanced(by: firstChunk), (toWrite - firstChunk) * MemoryLayout<Float32>.size)
            }
            // Release: data writes must be visible before head update
            _head.store((h + toWrite) % capacity, ordering: .releasing)
        }
        return toWrite
    }

    /// Read frames into an AudioBufferList. Fills with silence if insufficient data.
    /// Called from audio thread only (single consumer). Fully lock-free.
    func read(into ioData: UnsafeMutablePointer<AudioBufferList>, frameCount: Int) {
        let t = _tail.load(ordering: .relaxed)        // only reader reads tail
        let h = _head.load(ordering: .acquiring)      // acquire head from writer
        let available = (h - t + capacity) % capacity
        let toRead = min(frameCount, available)

        guard let outBuffer = ioData.pointee.mBuffers.mData?.assumingMemoryBound(to: Float32.self) else {
            return
        }

        if toRead > 0 {
            let firstChunk = min(toRead, capacity - t)
            memcpy(outBuffer, buffer.advanced(by: t), firstChunk * MemoryLayout<Float32>.size)
            if toRead > firstChunk {
                memcpy(outBuffer.advanced(by: firstChunk), buffer, (toRead - firstChunk) * MemoryLayout<Float32>.size)
            }
            // Release: reads must complete before tail update
            _tail.store((t + toRead) % capacity, ordering: .releasing)
        }

        // Fill remainder with silence
        if toRead < frameCount {
            memset(outBuffer.advanced(by: toRead), 0, (frameCount - toRead) * MemoryLayout<Float32>.size)
        }
    }

    /// Current number of frames available for reading (approximate, safe from any thread).
    var availableFrames: Int {
        let h = _head.load(ordering: .acquiring)
        let t = _tail.load(ordering: .acquiring)
        return (h - t + capacity) % capacity
    }

    /// Total capacity in frames.
    var totalCapacity: Int { capacity }

    /// Reset to empty (barge-in flush). Called from main thread.
    func reset() {
        _head.store(0, ordering: .releasing)
        _tail.store(0, ordering: .releasing)
    }
}

// MARK: - Voice Processor IO (audio-thread-accessible state)

/// Holds state accessed from the real-time audio thread via C render callbacks.
/// AIDEV-NOTE: Separated from VoiceProcessor (@MainActor) to avoid actor isolation
/// conflicts. C callbacks get a pointer to this via Unmanaged. The processing queue
/// handles resampling off the audio thread.
nonisolated private final class VoiceProcessorIO: @unchecked Sendable {
    let ringBuffer: AudioRingBuffer
    let inputAccumulator: UnsafeMutablePointer<Float32>
    var inputWritePos: Int = 0
    let inputChunkFrames: Int  // ~100ms at VPIO sample rate
    let processingBuffer: UnsafeMutablePointer<Float32>  // double-buffer for dispatch
    let processingQueue: DispatchQueue
    var chunkContinuation: AsyncStream<Data>.Continuation?
    var inputConverter: AVAudioConverter?
    /// VPIO's actual operating sample rate (queried from hardware).
    var sampleRate: Double = 44100

    /// Timestamp of last output level UI update. Accessed only from playback queue.
    var lastOutputLevelUpdate: CFAbsoluteTime = 0

    // Diagnostic counters (accessed from playback queue / audio thread respectively)
    var totalFramesWritten: Int = 0
    var totalFramesDropped: Int = 0
    /// Underrun counter — incremented on audio thread when ring buffer is empty during render.
    let underrunCount = Atomic<Int>(0)

    /// The AudioUnit reference needed by the input callback to call AudioUnitRender.
    var audioUnit: AudioUnit?

    /// Pre-allocated AudioBufferList for AudioUnitRender in the input callback.
    let renderBufferList: UnsafeMutablePointer<AudioBufferList>
    let renderBuffer: UnsafeMutablePointer<Float32>
    let renderBufferFrameCapacity: Int

    /// Weak back-reference for dispatching level updates to MainActor.
    weak var owner: VoiceProcessor?

    init(ringBufferCapacity: Int = 88200, inputChunkFrames: Int = 4410) {
        self.ringBuffer = AudioRingBuffer(capacity: ringBufferCapacity)
        self.inputChunkFrames = inputChunkFrames

        // Pre-allocate accumulation buffers (no allocation in audio callback)
        self.inputAccumulator = .allocate(capacity: inputChunkFrames)
        self.inputAccumulator.initialize(repeating: 0, count: inputChunkFrames)
        self.processingBuffer = .allocate(capacity: inputChunkFrames)
        self.processingBuffer.initialize(repeating: 0, count: inputChunkFrames)

        // Pre-allocate render buffer for AudioUnitRender
        // Sized for the max frames per callback (~512-1024 typical)
        self.renderBufferFrameCapacity = 4096
        self.renderBuffer = .allocate(capacity: renderBufferFrameCapacity)
        self.renderBuffer.initialize(repeating: 0, count: renderBufferFrameCapacity)

        // Create AudioBufferList for render
        self.renderBufferList = .allocate(capacity: 1)
        self.renderBufferList.pointee = AudioBufferList(
            mNumberBuffers: 1,
            mBuffers: AudioBuffer(
                mNumberChannels: 1,
                mDataByteSize: UInt32(renderBufferFrameCapacity * MemoryLayout<Float32>.size),
                mData: renderBuffer
            )
        )

        self.processingQueue = DispatchQueue(label: "com.navigator.voiceprocessor.processing",
                                              qos: .userInteractive)
    }

    deinit {
        inputAccumulator.deinitialize(count: inputChunkFrames)
        inputAccumulator.deallocate()
        processingBuffer.deinitialize(count: inputChunkFrames)
        processingBuffer.deallocate()
        renderBuffer.deinitialize(count: renderBufferFrameCapacity)
        renderBuffer.deallocate()
        renderBufferList.deallocate()
    }
}

// MARK: - Voice Processor Error

enum VoiceProcessorError: LocalizedError {
    case componentNotFound
    case audioUnitCreationFailed(OSStatus)
    case propertySetFailed(String, OSStatus)
    case initializationFailed(OSStatus)
    case startFailed(OSStatus)
    case converterCreationFailed

    var errorDescription: String? {
        switch self {
        case .componentNotFound:
            return "Voice Processing AudioUnit not found"
        case .audioUnitCreationFailed(let status):
            return "Failed to create VPIO AudioUnit (OSStatus \(status))"
        case .propertySetFailed(let prop, let status):
            return "Failed to set AudioUnit property '\(prop)' (OSStatus \(status))"
        case .initializationFailed(let status):
            return "Failed to initialize AudioUnit (OSStatus \(status))"
        case .startFailed(let status):
            return "Failed to start AudioUnit (OSStatus \(status))"
        case .converterCreationFailed:
            return "Failed to create audio format converter"
        }
    }
}

// MARK: - Voice Processor

/// Unified audio I/O using Voice Processing I/O (VPIO) AudioUnit.
/// AIDEV-NOTE: VPIO provides hardware echo cancellation (AEC) automatically.
/// It handles both mic input and speaker output through a single AudioUnit,
/// using the speaker signal as a reference to subtract echo from the mic.
/// VPIO must run at the hardware's native sample rate (queried at start).
/// Resampling: hardware Hz ↔ 16kHz (capture for Gemini) and 24kHz ↔ hardware Hz (playback).
@MainActor
@Observable
final class VoiceProcessor {

    // MARK: - Observable State

    private(set) var isRunning = false
    private(set) var isPlaying = false
    private(set) var inputLevel: Float = 0
    private(set) var outputLevel: Float = 0
    private(set) var audioChunks: AsyncStream<Data> = AsyncStream { _ in }

    // MARK: - Private State

    private var audioUnit: AudioUnit?
    private var io: VoiceProcessorIO?
    private var outputConverter: AVAudioConverter?  // 24kHz → hardware Hz

    // AIDEV-NOTE: Dedicated serial queue moves audio conversion off @MainActor,
    // preventing the feedback loop: schedule() → outputLevel update → SwiftUI re-render
    // → MainActor blocked → schedule() delayed → ring buffer overflow → glitchy audio.
    private let playbackQueue = DispatchQueue(label: "com.navigator.voiceprocessor.playback",
                                               qos: .userInteractive)

    // AIDEV-NOTE: Pre-allocated buffers reused in schedule() to avoid per-call allocation.
    // At 15-30 Gemini chunks/sec, allocating 2 AVAudioPCMBuffers per call creates
    // ~60 allocs/sec on @MainActor, increasing priority inversion risk with the audio thread.
    private var scheduleSrcBuffer: AVAudioPCMBuffer?
    private var scheduleDstBuffer: AVAudioPCMBuffer?

    /// Gemini's playback wire format: 24kHz mono Int16 PCM
    private let geminiFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16,
        sampleRate: 24000,
        channels: 1,
        interleaved: true
    )!

    /// VPIO's operating format: Float32 at the hardware's native sample rate.
    /// AIDEV-NOTE: macOS VPIO requires Float32 on the output bus. The sample rate
    /// must match the hardware — mismatches cause glitchy audio and DSP state faults.
    /// Created dynamically in start() after querying the hardware sample rate.
    private var vpioFormat: AVAudioFormat?

    /// Target capture format for Gemini: 16kHz mono Float32 (intermediate for resampling)
    private let captureTargetFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 16000,
        channels: 1,
        interleaved: false
    )!

    // MARK: - Lifecycle

    func start() throws {
        guard !isRunning else { return }

        // Find VPIO component
        var desc = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_VoiceProcessingIO,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        guard let component = AudioComponentFindNext(nil, &desc) else {
            throw VoiceProcessorError.componentNotFound
        }

        // Create AudioUnit
        var unit: AudioUnit?
        var status = AudioComponentInstanceNew(component, &unit)
        guard status == noErr, let unit else {
            throw VoiceProcessorError.audioUnitCreationFailed(status)
        }

        // Enable input on bus 1
        var enableFlag: UInt32 = 1
        status = AudioUnitSetProperty(
            unit,
            kAudioOutputUnitProperty_EnableIO,
            kAudioUnitScope_Input,
            1,
            &enableFlag,
            UInt32(MemoryLayout<UInt32>.size)
        )
        // AIDEV-NOTE: On macOS, VPIO may return -10865 (kAudioUnitErr_PropertyNotWritable)
        // for EnableIO because both I/O buses are always enabled. This is expected — not an error.
        if status != noErr && status != -10865 {
            AudioComponentInstanceDispose(unit)
            throw VoiceProcessorError.propertySetFailed("EnableIO", status)
        }

        // AIDEV-NOTE: Query VPIO's native format to determine the hardware sample rate.
        // VPIO does NOT transparently resample — mismatched rates cause glitchy audio.
        var nativeFormat = AudioStreamBasicDescription()
        var formatSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        status = AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat,
                                      kAudioUnitScope_Output, 0, &nativeFormat, &formatSize)
        let sampleRate: Double
        if status == noErr && nativeFormat.mSampleRate > 0 {
            sampleRate = nativeFormat.mSampleRate
        } else {
            sampleRate = 44100  // fallback
        }
        print("[VoiceProcessor] Hardware sample rate: \(sampleRate)Hz")

        // Create VPIO format at hardware's native sample rate
        guard let vpioFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                           sampleRate: sampleRate, channels: 1,
                                           interleaved: false) else {
            AudioComponentInstanceDispose(unit)
            throw VoiceProcessorError.converterCreationFailed
        }
        self.vpioFormat = vpioFmt

        // Create VoiceProcessorIO with buffer sizes matched to actual sample rate
        let chunkFrames = Int(sampleRate * 0.1)   // 100ms
        // AIDEV-NOTE: 60 seconds accommodates any Gemini response arriving faster than
        // real-time (~2-3x). At 48kHz Float32 this is ~11.5MB — trivial for desktop.
        // Gemini Live responses are typically <20s but we size generously to avoid the
        // ring buffer overflow that caused "speeding up / overlapping" audio artifacts.
        let ringCapacity = Int(sampleRate * 60)    // 60 seconds
        let io = VoiceProcessorIO(ringBufferCapacity: ringCapacity, inputChunkFrames: chunkFrames)
        let (stream, continuation) = AsyncStream.makeStream(of: Data.self, bufferingPolicy: .bufferingNewest(10))
        self.audioChunks = stream
        io.chunkContinuation = continuation
        io.owner = self
        io.sampleRate = sampleRate

        // Create input converter: hardware Hz Float32 → 16kHz Float32
        guard let inputConverter = AVAudioConverter(from: vpioFmt, to: captureTargetFormat) else {
            AudioComponentInstanceDispose(unit)
            throw VoiceProcessorError.converterCreationFailed
        }
        io.inputConverter = inputConverter

        // Create output converter: 24kHz Int16 → hardware Hz Float32
        guard let outputConv = AVAudioConverter(from: geminiFormat, to: vpioFmt) else {
            AudioComponentInstanceDispose(unit)
            throw VoiceProcessorError.converterCreationFailed
        }
        self.outputConverter = outputConv

        // Pre-allocate reusable buffers for schedule() — 1-second capacity handles any chunk size
        self.scheduleSrcBuffer = AVAudioPCMBuffer(pcmFormat: geminiFormat, frameCapacity: 24000)
        let maxDstFrames = AVAudioFrameCount(sampleRate / geminiFormat.sampleRate * 24000) + 1
        self.scheduleDstBuffer = AVAudioPCMBuffer(pcmFormat: vpioFmt, frameCapacity: maxDstFrames)

        // AIDEV-NOTE: Derive ASBD directly from vpioFmt to ensure perfect consistency
        // between the AVAudioFormat used for converters and what's set on the VPIO buses.
        // Hand-rolling ASBD separately risks flag mismatches (e.g. missing
        // kAudioFormatFlagIsNonInterleaved) which can trigger VPIO DSP state faults.
        var asbd = vpioFmt.streamDescription.pointee
        let asbdSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)

        // Bus 1 output scope = mic data format we receive
        status = AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat,
                                      kAudioUnitScope_Output, 1, &asbd, asbdSize)
        if status != noErr {
            AudioComponentInstanceDispose(unit)
            throw VoiceProcessorError.propertySetFailed("StreamFormat bus 1 output", status)
        }

        // Bus 0 input scope = speaker data format we provide
        status = AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat,
                                      kAudioUnitScope_Input, 0, &asbd, asbdSize)
        if status != noErr {
            AudioComponentInstanceDispose(unit)
            throw VoiceProcessorError.propertySetFailed("StreamFormat bus 0 input", status)
        }

        // Store AudioUnit reference for input callback's AudioUnitRender call
        io.audioUnit = unit
        self.io = io

        // Set input callback (bus 1) — called when mic data is available
        let ioPtr = Unmanaged.passUnretained(io).toOpaque()
        var inputCallbackStruct = AURenderCallbackStruct(
            inputProc: inputCallback,
            inputProcRefCon: ioPtr
        )
        status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_SetInputCallback,
                                      kAudioUnitScope_Global, 1,
                                      &inputCallbackStruct,
                                      UInt32(MemoryLayout<AURenderCallbackStruct>.size))
        if status != noErr {
            AudioComponentInstanceDispose(unit)
            throw VoiceProcessorError.propertySetFailed("InputCallback", status)
        }

        // Set render callback (bus 0) — called when speaker needs data
        var renderCallbackStruct = AURenderCallbackStruct(
            inputProc: outputRenderCallback,
            inputProcRefCon: ioPtr
        )
        status = AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback,
                                      kAudioUnitScope_Input, 0,
                                      &renderCallbackStruct,
                                      UInt32(MemoryLayout<AURenderCallbackStruct>.size))
        if status != noErr {
            AudioComponentInstanceDispose(unit)
            throw VoiceProcessorError.propertySetFailed("RenderCallback", status)
        }

        // Initialize
        status = AudioUnitInitialize(unit)
        if status != noErr {
            AudioComponentInstanceDispose(unit)
            throw VoiceProcessorError.initializationFailed(status)
        }

        // Start
        status = AudioOutputUnitStart(unit)
        if status != noErr {
            AudioUnitUninitialize(unit)
            AudioComponentInstanceDispose(unit)
            throw VoiceProcessorError.startFailed(status)
        }

        self.audioUnit = unit
        isRunning = true
        print("[VoiceProcessor] VPIO started at \(Int(sampleRate))Hz (hardware AEC enabled)")
    }

    func stop() {
        if let unit = audioUnit {
            AudioOutputUnitStop(unit)
            AudioUnitUninitialize(unit)
            AudioComponentInstanceDispose(unit)
        }
        audioUnit = nil
        // Drain pending playback conversions before releasing shared resources
        playbackQueue.sync {}
        io?.chunkContinuation?.finish()
        io?.chunkContinuation = nil
        io?.audioUnit = nil
        io?.owner = nil
        io = nil
        outputConverter = nil
        vpioFormat = nil
        scheduleSrcBuffer = nil
        scheduleDstBuffer = nil
        isRunning = false
        isPlaying = false
        inputLevel = 0
        outputLevel = 0
        print("[VoiceProcessor] Stopped")
    }

    // MARK: - Playback

    /// Schedule 24kHz Int16 PCM data from Gemini for playback.
    /// AIDEV-NOTE: Lightweight dispatcher — captures references on @MainActor,
    /// then hands all compute (conversion, ring buffer write, RMS) to playbackQueue.
    /// This breaks the MainActor starvation feedback loop that caused ring buffer overflow.
    func schedule(_ data: Data) {
        guard let io, let outputConverter, data.count >= 2 else { return }
        guard let srcBuffer = scheduleSrcBuffer, let dstBuffer = scheduleDstBuffer else { return }

        if !isPlaying { isPlaying = true }

        // Capture references before dispatching (reference copies, not data copies).
        // nonisolated(unsafe) suppresses Sendable warning — safe because playbackQueue
        // is serial and these objects are only accessed from this queue during playback.
        nonisolated(unsafe) let converter = outputConverter
        nonisolated(unsafe) let srcBuf = srcBuffer
        nonisolated(unsafe) let dstBuf = dstBuffer

        playbackQueue.async { [weak self] in
            let srcFrameCount = AVAudioFrameCount(data.count / 2)
            guard srcFrameCount <= srcBuf.frameCapacity else { return }

            // Fill source buffer
            srcBuf.frameLength = srcFrameCount
            data.withUnsafeBytes { raw in
                guard let src = raw.baseAddress else { return }
                if let dst = srcBuf.int16ChannelData?[0] {
                    memcpy(dst, src, data.count)
                }
            }

            // Convert 24kHz Int16 → hardware Hz Float32
            dstBuf.frameLength = 0
            var error: NSError?
            var consumed = false
            converter.convert(to: dstBuf, error: &error) { _, outStatus in
                if consumed {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                consumed = true
                outStatus.pointee = .haveData
                return srcBuf
            }
            guard error == nil, dstBuf.frameLength > 0 else { return }

            // Write to ring buffer with overflow detection and fill-level logging
            if let floatData = dstBuf.floatChannelData?[0] {
                let convertedFrames = Int(dstBuf.frameLength)
                let written = io.ringBuffer.write(floatData, count: convertedFrames)
                io.totalFramesWritten += convertedFrames
                if written < convertedFrames {
                    let dropped = convertedFrames - written
                    io.totalFramesDropped += dropped
                    let fillPct = Int(Double(io.ringBuffer.availableFrames) / Double(io.ringBuffer.totalCapacity) * 100)
                    print("[VoiceProcessor] Ring buffer overflow: dropped \(dropped) frames (buffer \(fillPct)% full, total dropped: \(io.totalFramesDropped))")
                }

                // Throttle UI updates to ~20Hz to reduce MainActor/SwiftUI pressure
                let now = CFAbsoluteTimeGetCurrent()
                if now - io.lastOutputLevelUpdate > 0.05 {
                    io.lastOutputLevelUpdate = now
                    let rms = vDSP.rootMeanSquare(UnsafeBufferPointer(start: floatData, count: convertedFrames))
                    let level = VoiceProcessor.normalizeRMS(rms)
                    Task { @MainActor [weak self] in
                        self?.outputLevel = level
                    }
                }
            }
        }
    }

    /// Flush all queued playback audio — used for barge-in.
    func flush() {
        // Drain pending conversions before flushing to prevent stale data writes after reset
        playbackQueue.sync {}
        io?.ringBuffer.reset()
        outputConverter?.reset()
        isPlaying = false
        outputLevel = 0
    }

    /// Reset converter state between responses (normal turn completion, not barge-in).
    /// AIDEV-NOTE: The converter's FIR filter retains samples from the previous response
    /// in its delay line. Without reset, stale filter state contaminates the next response.
    /// Unlike flush(), this does NOT reset the ring buffer — remaining audio should drain naturally.
    func playbackDidFinish() {
        nonisolated(unsafe) let converter = outputConverter
        playbackQueue.async { [weak self] in
            guard let io = self?.io else { return }
            // Log per-response stats
            let written = io.totalFramesWritten
            let dropped = io.totalFramesDropped
            let underruns = io.underrunCount.load(ordering: .relaxed)
            let buffered = io.ringBuffer.availableFrames
            let durationSec = Double(written) / (io.sampleRate > 0 ? io.sampleRate : 48000)
            print("[VoiceProcessor] Response stats: \(written) frames written (\(String(format: "%.1f", durationSec))s), \(dropped) dropped, \(underruns) underruns, \(buffered) frames still buffered")
            // Reset counters for next response
            io.totalFramesWritten = 0
            io.totalFramesDropped = 0
            io.underrunCount.store(0, ordering: .relaxed)

            converter?.reset()
            Task { @MainActor [weak self] in
                self?.outputLevel = 0
            }
        }
    }

    /// Update input level from the processing queue (called via MainActor dispatch).
    func updateInputLevel(_ level: Float) {
        inputLevel = level
    }

    // MARK: - Normalization

    /// Convert raw RMS to normalized level (0.0–1.0) using power curve.
    nonisolated static func normalizeRMS(_ rms: Float) -> Float {
        guard rms > 0.002 else { return 0 }  // noise floor
        return min(pow(rms, 0.4) * 1.8, 1.0)
    }
}

// MARK: - C Audio Callbacks

/// Input callback — called on the real-time audio thread when mic data is available.
/// AIDEV-NOTE: Must be allocation-free and lock-free on the audio thread.
/// We accumulate frames in a pre-allocated buffer and dispatch to a processing queue
/// for resampling (which involves AVAudioConverter, not real-time safe).
/// nonisolated required: approachable concurrency defaults free functions to @MainActor,
/// but C function pointers cannot carry actor isolation.
nonisolated private func inputCallback(
    inRefCon: UnsafeMutableRawPointer,
    ioActionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
    inTimeStamp: UnsafePointer<AudioTimeStamp>,
    inBusNumber: UInt32,
    inNumberFrames: UInt32,
    ioData: UnsafeMutablePointer<AudioBufferList>?
) -> OSStatus {
    let io = Unmanaged<VoiceProcessorIO>.fromOpaque(inRefCon).takeUnretainedValue()
    guard let audioUnit = io.audioUnit else { return noErr }

    // Ensure we don't overflow the render buffer
    let frameCount = min(Int(inNumberFrames), io.renderBufferFrameCapacity)

    // Update render buffer size for this callback
    io.renderBufferList.pointee.mBuffers.mDataByteSize = UInt32(frameCount * MemoryLayout<Float32>.size)

    // Pull mic data from VPIO
    let status = AudioUnitRender(audioUnit, ioActionFlags, inTimeStamp, inBusNumber,
                                  UInt32(frameCount), io.renderBufferList)
    guard status == noErr else { return status }

    // Copy Float32 samples into accumulation buffer
    let spaceLeft = io.inputChunkFrames - io.inputWritePos
    let toCopy = min(frameCount, spaceLeft)
    memcpy(io.inputAccumulator.advanced(by: io.inputWritePos),
           io.renderBuffer,
           toCopy * MemoryLayout<Float32>.size)
    io.inputWritePos += toCopy

    // When chunk is full, dispatch for processing
    if io.inputWritePos >= io.inputChunkFrames {
        // Double-buffer swap: copy accumulator to processing buffer
        memcpy(io.processingBuffer, io.inputAccumulator, io.inputChunkFrames * MemoryLayout<Float32>.size)
        io.inputWritePos = 0

        // Copy any remaining frames from this callback into the next chunk
        if toCopy < frameCount {
            let remaining = frameCount - toCopy
            memcpy(io.inputAccumulator,
                   io.renderBuffer.advanced(by: toCopy),
                   remaining * MemoryLayout<Float32>.size)
            io.inputWritePos = remaining
        }

        let chunkFrames = io.inputChunkFrames
        nonisolated(unsafe) let processingBuffer = io.processingBuffer

        io.processingQueue.async { [weak io] in
            guard let io else { return }
            processInputChunk(io: io, buffer: processingBuffer, frameCount: chunkFrames)
        }
    }

    return noErr
}

/// Process accumulated mic data: resample 44100Hz Float32 → 16kHz Float32, convert to Int16, yield to stream.
/// Runs on the processing queue (NOT the audio thread).
nonisolated private func processInputChunk(io: VoiceProcessorIO, buffer: UnsafeMutablePointer<Float32>, frameCount: Int) {
    guard let converter = io.inputConverter else { return }

    // Wrap raw Float32 in an AVAudioPCMBuffer at VPIO's sample rate
    let srcFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: io.sampleRate, channels: 1, interleaved: false)!
    guard let srcBuffer = AVAudioPCMBuffer(pcmFormat: srcFormat, frameCapacity: AVAudioFrameCount(frameCount)) else { return }
    srcBuffer.frameLength = AVAudioFrameCount(frameCount)
    if let dst = srcBuffer.floatChannelData?[0] {
        memcpy(dst, buffer, frameCount * MemoryLayout<Float32>.size)
    }

    // Convert VPIO sample rate → 16kHz Float32 for Gemini
    let targetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    let outputFrameCount = AVAudioFrameCount(Double(frameCount) * 16000.0 / io.sampleRate) + 1
    guard let dstBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outputFrameCount) else { return }

    var error: NSError?
    var consumed = false
    converter.convert(to: dstBuffer, error: &error) { _, outStatus in
        if consumed {
            outStatus.pointee = .noDataNow
            return nil
        }
        consumed = true
        outStatus.pointee = .haveData
        return srcBuffer
    }

    guard error == nil, dstBuffer.frameLength > 0 else { return }

    let resampled = Int(dstBuffer.frameLength)
    guard let floatData = dstBuffer.floatChannelData?[0] else { return }

    // Convert Float32 → Int16 via vDSP for Gemini's wire format
    var int16Data = [Int16](repeating: 0, count: resampled)
    var scale: Float = 32767.0
    var scaledFloats = [Float](repeating: 0, count: resampled)
    vDSP_vsmul(floatData, 1, &scale, &scaledFloats, 1, vDSP_Length(resampled))
    vDSP_vfix16(scaledFloats, 1, &int16Data, 1, vDSP_Length(resampled))

    // Convert to Data
    let data = int16Data.withUnsafeBufferPointer { buf in
        Data(bytes: buf.baseAddress!, count: resampled * MemoryLayout<Int16>.size)
    }

    // Compute RMS from Float32 data for waveform visualization
    let rms = vDSP.rootMeanSquare(UnsafeBufferPointer(start: floatData, count: resampled))
    let normalized = VoiceProcessor.normalizeRMS(rms)

    // Dispatch level update to MainActor
    Task { @MainActor [weak owner = io.owner] in
        owner?.updateInputLevel(normalized)
    }

    io.chunkContinuation?.yield(data)
}

/// Output render callback — called on the real-time audio thread when the speaker needs data.
/// AIDEV-NOTE: Reads from ring buffer directly. When empty, ring buffer fills silence automatically.
/// No jitter buffer — at balanced producer/consumer rates, even brief underruns are inaudible,
/// while a jitter buffer turns 1-2ms gaps into 100ms+ silence (causing "cuts in and out").
nonisolated private func outputRenderCallback(
    inRefCon: UnsafeMutableRawPointer,
    ioActionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
    inTimeStamp: UnsafePointer<AudioTimeStamp>,
    inBusNumber: UInt32,
    inNumberFrames: UInt32,
    ioData: UnsafeMutablePointer<AudioBufferList>?
) -> OSStatus {
    guard let ioData else { return noErr }
    let io = Unmanaged<VoiceProcessorIO>.fromOpaque(inRefCon).takeUnretainedValue()
    // Track underruns: if buffer has fewer frames than requested, it's a partial underrun
    let available = io.ringBuffer.availableFrames
    if available > 0 && available < Int(inNumberFrames) {
        io.underrunCount.wrappingAdd(1, ordering: .relaxed)
    }
    io.ringBuffer.read(into: ioData, frameCount: Int(inNumberFrames))
    return noErr
}
