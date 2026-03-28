import AVFAudio
import Accelerate
import Foundation
import GeminiLiveClient

/// Captures microphone audio, downsamples to 16kHz mono Int16 PCM,
/// and delivers chunks via an async stream.
///
/// AIDEV-NOTE: Does NOT own the AVAudioEngine. The engine is shared with
/// AudioPlayback and managed by AppCoordinator. This class only installs/
/// removes the input tap and manages the async chunk stream.
@Observable
final class AudioCapture {

    private weak var audioEngine: AVAudioEngine?
    private var chunkContinuation: AsyncStream<Data>.Continuation?
    // AIDEV-NOTE: audioChunks stream is created in start() to ensure the continuation
    // exists before the audio tap is installed. Creating it lazily in a computed property
    // caused a race where the tap captured a nil continuation.
    private(set) var audioChunks: AsyncStream<Data> = AsyncStream { _ in }

    /// Whether the mic is currently capturing.
    private(set) var isCapturing = false

    /// RMS audio level (0.0–1.0) of the most recent captured buffer.
    /// AIDEV-NOTE: Computed from Float32 data in the input tap callback, dispatched to
    /// main thread for @Observable. Used by WaveformView to show user's mic level.
    private(set) var currentLevel: Float = 0

    /// Configure and install the input tap on the shared engine.
    /// The engine must NOT be started yet — caller starts it after both
    /// capture and playback are configured.
    func start(engine: AVAudioEngine) throws {
        guard !isCapturing else { return }

        // Create fresh stream and continuation for this capture session
        let (stream, continuation) = AsyncStream.makeStream(of: Data.self, bufferingPolicy: .bufferingNewest(10))
        self.audioChunks = stream
        self.chunkContinuation = continuation
        self.audioEngine = engine

        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)

        print("[AudioCapture] Input format: sampleRate=\(inputFormat.sampleRate), channels=\(inputFormat.channelCount), bitsPerChannel=\(inputFormat.streamDescription.pointee.mBitsPerChannel)")

        // Validate input format — outputFormat(forBus:0) can return an invalid
        // format (0 channels, 0 sample rate) if the mic isn't accessible.
        guard inputFormat.channelCount > 0, inputFormat.sampleRate > 0 else {
            throw GeminiLiveError.unknown(
                "Invalid input format (channels=\(inputFormat.channelCount), sampleRate=\(inputFormat.sampleRate)). "
                + "Microphone may not be accessible — check System Settings > Privacy > Microphone."
            )
        }

        // Target format: 16kHz, mono, Float32 (we convert to Int16 after)
        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16000,
            channels: 1,
            interleaved: false
        ) else {
            throw GeminiLiveError.unknown("Failed to create target audio format")
        }

        // Use AVAudioConverter for high-quality resampling
        guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw GeminiLiveError.unknown("Failed to create audio converter from \(inputFormat) to \(targetFormat)")
        }

        print("[AudioCapture] Converter created: \(inputFormat.sampleRate)Hz → 16000Hz")

        // Buffer size: ~100ms at 16kHz = 1600 frames
        let targetFrameCount: AVAudioFrameCount = 1600

        var chunkCount = 0
        inputNode.installTap(onBus: 0, bufferSize: 4096, format: inputFormat) { buffer, _ in
            guard let convertedBuffer = AVAudioPCMBuffer(
                pcmFormat: targetFormat,
                frameCapacity: targetFrameCount
            ) else { return }

            var error: NSError?
            let status = converter.convert(to: convertedBuffer, error: &error) { _, outStatus in
                outStatus.pointee = .haveData
                return buffer
            }

            guard status != .error, error == nil else { return }

            // Convert Float32 to Int16 using Accelerate (vDSP)
            let frameCount = Int(convertedBuffer.frameLength)
            guard frameCount > 0,
                  let floatData = convertedBuffer.floatChannelData?[0] else { return }

            var int16Data = [Int16](repeating: 0, count: frameCount)

            // Scale Float32 [-1.0, 1.0] to Int16 range [-32768, 32767]
            var scale: Float = 32767.0
            var scaledFloats = [Float](repeating: 0, count: frameCount)
            vDSP_vsmul(floatData, 1, &scale, &scaledFloats, 1, vDSP_Length(frameCount))
            vDSP_vfix16(scaledFloats, 1, &int16Data, 1, vDSP_Length(frameCount))

            // Convert to Data (little-endian, which is native on ARM/x86)
            let data = int16Data.withUnsafeBufferPointer { buffer in
                Data(buffer: buffer.baseAddress!.withMemoryRebound(to: UInt8.self, capacity: frameCount * 2) { ptr in
                    UnsafeBufferPointer(start: ptr, count: frameCount * 2)
                })
            }

            // Compute normalized RMS level from Float32 data for waveform visualization
            let rms = vDSP.rootMeanSquare(
                UnsafeBufferPointer(start: floatData, count: frameCount)
            )
            let normalized = AudioCapture.normalizeRMS(rms)
            Task { @MainActor [weak self] in
                self?.currentLevel = normalized
            }

            continuation.yield(data)
            chunkCount += 1
            if chunkCount <= 5 || chunkCount % 100 == 0 {
                print("[AudioCapture] Chunk #\(chunkCount): \(data.count) bytes (\(frameCount) frames)")
            }
        }

        isCapturing = true
        print("[AudioCapture] Tap installed, ready for engine start")
    }

    /// Remove the input tap and finish the chunk stream.
    /// Does NOT stop the shared engine — caller handles that.
    func stop() {
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine = nil
        isCapturing = false
        currentLevel = 0
        chunkContinuation?.finish()
        chunkContinuation = nil
    }

    /// Convert raw RMS to normalized level (0.0–1.0) using power curve.
    /// More aggressive than log-linear — quiet speech (0.01 RMS) maps to ~0.29,
    /// moderate speech (0.05) to ~0.54, loud (0.1+) to ~0.72+.
    private static func normalizeRMS(_ rms: Float) -> Float {
        guard rms > 0.002 else { return 0 }  // noise floor
        return min(pow(rms, 0.4) * 1.8, 1.0)
    }
}
