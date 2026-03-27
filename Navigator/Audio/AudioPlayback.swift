import AVFAudio
import Foundation

/// Plays PCM audio chunks (24kHz mono Int16) received from the Gemini Live API.
/// Supports barge-in by flushing the playback queue.
///
/// AIDEV-NOTE: Does NOT own the AVAudioEngine. The engine is shared with
/// AudioCapture and managed by AppCoordinator. This class only attaches/
/// detaches the player node.
@Observable
final class AudioPlayback {

    private weak var audioEngine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    let playbackFormat: AVAudioFormat

    /// Whether audio is currently playing.
    private(set) var isPlaying = false

    init() {
        // Gemini outputs 24kHz mono Int16 PCM
        self.playbackFormat = AVAudioFormat(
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
        engine.connect(player, to: engine.mainMixerNode, format: playbackFormat)

        self.audioEngine = engine
        self.playerNode = player
        print("[AudioPlayback] Player attached to shared engine")
    }

    /// Begin playback (call after engine is started).
    func play() {
        playerNode?.play()
    }

    /// Schedule a PCM audio chunk for playback.
    /// Data should be Int16, 24kHz, mono, little-endian.
    func schedule(_ data: Data) {
        guard let playerNode, data.count >= 2 else { return }

        let frameCount = AVAudioFrameCount(data.count / 2) // Int16 = 2 bytes per frame

        guard let buffer = AVAudioPCMBuffer(
            pcmFormat: playbackFormat,
            frameCapacity: frameCount
        ) else { return }

        buffer.frameLength = frameCount

        // Copy raw PCM data into the buffer
        data.withUnsafeBytes { rawBuffer in
            guard let src = rawBuffer.baseAddress else { return }
            if let dst = buffer.int16ChannelData?[0] {
                memcpy(dst, src, data.count)
            }
        }

        playerNode.scheduleBuffer(buffer) {
            Task { @MainActor [weak self] in
                self?.isPlaying = false
            }
        }
        isPlaying = true
    }

    /// Flush all scheduled audio — used for barge-in (user interrupted Navi).
    func flush() {
        playerNode?.stop()
        playerNode?.play() // Restart the player so it's ready for new audio
        isPlaying = false
    }

    /// Detach the player node. Does NOT stop the shared engine.
    func stop() {
        playerNode?.stop()
        if let player = playerNode, let engine = audioEngine {
            engine.detach(player)
        }
        playerNode = nil
        audioEngine = nil
        isPlaying = false
    }
}
