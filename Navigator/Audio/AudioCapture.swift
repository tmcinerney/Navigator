import AVFAudio
import Accelerate
import Foundation
import GeminiLiveClient

/// Captures microphone audio, downsamples to 16kHz mono Int16 PCM,
/// and delivers chunks via an async stream.
@Observable
final class AudioCapture {

    private var audioEngine: AVAudioEngine?
    // AIDEV-NOTE: nonisolated(unsafe) because the tap callback runs on the audio thread
    nonisolated(unsafe) private var chunkContinuation: AsyncStream<Data>.Continuation?

    /// Whether the mic is currently capturing.
    private(set) var isCapturing = false

    /// Stream of PCM audio chunks (Int16, 16kHz, mono).
    /// Each chunk is approximately 100ms of audio.
    var audioChunks: AsyncStream<Data> {
        AsyncStream { continuation in
            self.chunkContinuation = continuation
        }
    }

    /// Start capturing audio from the default microphone.
    func start() throws {
        guard !isCapturing else { return }

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)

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
            throw GeminiLiveError.unknown("Failed to create audio converter")
        }

        // Buffer size: ~100ms at 16kHz = 1600 frames
        let targetFrameCount: AVAudioFrameCount = 1600
        let continuation = self.chunkContinuation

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

            continuation?.yield(data)
        }

        try engine.start()
        self.audioEngine = engine
        isCapturing = true
    }

    /// Stop capturing audio.
    func stop() {
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine?.stop()
        audioEngine = nil
        isCapturing = false
        chunkContinuation?.finish()
        chunkContinuation = nil
    }
}
