import AVFAudio
import Accelerate
import Foundation

/// Plays PCM audio chunks (24kHz mono Int16) received from the Gemini Live API.
/// Supports barge-in by flushing the playback queue.
///
/// AIDEV-NOTE: Does NOT own the AVAudioEngine. The engine is shared with
/// AudioCapture and managed by AppCoordinator. This class only attaches/
/// detaches the player node.
///
/// AIDEV-NOTE: When voice processing (AEC) is enabled, the VP aggregate device
/// requires matching input/output sample rates. The player must connect at the
/// engine's native format (typically 48kHz) — NOT Gemini's 24kHz — and we
/// resample before scheduling. Without this, engine.start() fails with -10875.
/// When VP is NOT active, the player connects directly at 24kHz (no conversion).
@Observable
final class AudioPlayback {

    private weak var audioEngine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var converter: AVAudioConverter?

    /// Gemini's wire format: 24kHz mono Int16 PCM
    private let geminiFormat: AVAudioFormat

    /// The format used for the player node connection (may differ from geminiFormat when VP is active)
    private var connectionFormat: AVAudioFormat?

    /// Whether conversion is needed (when connectionFormat != geminiFormat)
    private var needsConversion = false

    /// Whether audio is currently playing.
    private(set) var isPlaying = false

    /// RMS audio level (0.0–1.0) of the most recently scheduled buffer.
    /// AIDEV-NOTE: Computed via vDSP from the raw Int16 PCM data before conversion/scheduling.
    /// Used by WaveformView to show Navi's output level.
    private(set) var currentLevel: Float = 0

    /// Timestamp of the last buffer scheduled for playback.
    /// AIDEV-NOTE: Used by AppCoordinator for echo suppression. generationComplete/turnComplete
    /// fires BEFORE all queued buffers finish playing through the speaker, so we track the
    /// actual last schedule time and suppress mic until well after playback truly ends.
    private(set) var lastBufferScheduledAt: Date?

    init() {
        self.geminiFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: 24000,
            channels: 1,
            interleaved: true
        )!
    }

    /// Attach the player node to the shared engine.
    /// The engine must NOT be started yet — caller starts it after both
    /// capture and playback are configured.
    func start(engine: AVAudioEngine) {
        let player = AVAudioPlayerNode()
        engine.attach(player)

        let isVP = engine.inputNode.isVoiceProcessingEnabled
        let format: AVAudioFormat

        if isVP {
            // VP active: connect at engine's output format so VP aggregate device
            // has matching I/O rates. We'll resample 24kHz → engine rate.
            format = engine.outputNode.outputFormat(forBus: 0)
            needsConversion = true

            if let conv = AVAudioConverter(from: geminiFormat, to: format) {
                self.converter = conv
                print("[AudioPlayback] VP mode: 24kHz Int16 → \(format.sampleRate)Hz, \(format.channelCount)ch")
            } else {
                print("[AudioPlayback] WARNING: Could not create format converter")
            }
        } else {
            // No VP: connect directly at Gemini's 24kHz format (no conversion needed)
            format = geminiFormat
            needsConversion = false
            print("[AudioPlayback] Direct mode: 24kHz Int16 mono")
        }

        engine.connect(player, to: engine.mainMixerNode, format: format)

        self.connectionFormat = format
        self.audioEngine = engine
        self.playerNode = player
        print("[AudioPlayback] Player attached at \(format.sampleRate)Hz")
    }

    /// Begin playback (call after engine is started).
    func play() {
        playerNode?.play()
    }

    /// Schedule a PCM audio chunk for playback.
    /// Data should be Int16, 24kHz, mono, little-endian (Gemini's format).
    func schedule(_ data: Data) {
        guard let playerNode, data.count >= 2 else { return }

        let srcFrameCount = AVAudioFrameCount(data.count / 2) // Int16 = 2 bytes/frame

        // Create source buffer in Gemini's format
        guard let srcBuffer = AVAudioPCMBuffer(
            pcmFormat: geminiFormat,
            frameCapacity: srcFrameCount
        ) else { return }

        srcBuffer.frameLength = srcFrameCount
        data.withUnsafeBytes { rawBuffer in
            guard let src = rawBuffer.baseAddress else { return }
            if let dst = srcBuffer.int16ChannelData?[0] {
                memcpy(dst, src, data.count)
            }
        }

        // Compute normalized RMS level from Int16 PCM for waveform visualization
        let frameCountInt = Int(srcFrameCount)
        data.withUnsafeBytes { rawBuffer in
            guard let src = rawBuffer.bindMemory(to: Int16.self).baseAddress else { return }
            var floats = [Float](repeating: 0, count: frameCountInt)
            vDSP_vflt16(src, 1, &floats, 1, vDSP_Length(frameCountInt))
            var scale: Float = 1.0 / 32768.0
            vDSP_vsmul(floats, 1, &scale, &floats, 1, vDSP_Length(frameCountInt))
            currentLevel = Self.normalizeRMS(vDSP.rootMeanSquare(floats))
        }

        let bufferToSchedule: AVAudioPCMBuffer
        if needsConversion, let converter, let connectionFormat {
            // Convert 24kHz → engine rate (e.g. 48kHz)
            let ratio = connectionFormat.sampleRate / geminiFormat.sampleRate
            let dstFrameCount = AVAudioFrameCount(Double(srcFrameCount) * ratio) + 1

            guard let dstBuffer = AVAudioPCMBuffer(
                pcmFormat: connectionFormat,
                frameCapacity: dstFrameCount
            ) else { return }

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
            bufferToSchedule = dstBuffer
        } else {
            // No conversion needed — schedule source buffer directly
            bufferToSchedule = srcBuffer
        }

        playerNode.scheduleBuffer(bufferToSchedule) {
            Task { @MainActor [weak self] in
                self?.isPlaying = false
            }
        }
        isPlaying = true
        lastBufferScheduledAt = Date()
    }

    /// Flush all scheduled audio — used for barge-in (user interrupted Navi).
    func flush() {
        playerNode?.stop()
        converter?.reset()
        playerNode?.play() // Restart the player so it's ready for new audio
        isPlaying = false
        currentLevel = 0
    }

    /// Detach the player node. Does NOT stop the shared engine.
    func stop() {
        playerNode?.stop()
        if let player = playerNode, let engine = audioEngine {
            engine.detach(player)
        }
        playerNode = nil
        audioEngine = nil
        converter = nil
        connectionFormat = nil
        needsConversion = false
        isPlaying = false
        currentLevel = 0
        lastBufferScheduledAt = nil
    }

    /// Convert raw RMS to normalized level (0.0–1.0) using power curve.
    /// More aggressive than log-linear — quiet speech (0.01 RMS) maps to ~0.29,
    /// moderate speech (0.05) to ~0.54, loud (0.1+) to ~0.72+.
    private static func normalizeRMS(_ rms: Float) -> Float {
        guard rms > 0.002 else { return 0 }  // noise floor
        return min(pow(rms, 0.4) * 1.8, 1.0)
    }
}
