import AVFAudio
import Foundation

/// Plays PCM audio chunks (24kHz mono Int16) received from the Gemini Live API.
/// Supports barge-in by flushing the playback queue.
@Observable
final class AudioPlayback {

    private var audioEngine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private let playbackFormat: AVAudioFormat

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

    /// Start the playback engine.
    func start() throws {
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()

        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: playbackFormat)

        try engine.start()
        player.play()

        self.audioEngine = engine
        self.playerNode = player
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

        playerNode.scheduleBuffer(buffer) { [weak self] in
            Task { @MainActor in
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

    /// Stop the playback engine entirely.
    func stop() {
        playerNode?.stop()
        audioEngine?.stop()
        playerNode = nil
        audioEngine = nil
        isPlaying = false
    }
}
