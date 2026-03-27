import Foundation

// MARK: - Realtime Input Messages (sent to server)

/// Wrapper for sending audio data to the Gemini Live API.
public struct RealtimeAudioInput: Codable, Sendable {
    public let realtimeInput: RealtimeInputPayload

    public init(audioData: Data, sampleRate: Int = 16000) {
        self.realtimeInput = RealtimeInputPayload(
            audio: BlobData(
                data: audioData.base64EncodedString(),
                mimeType: "audio/pcm;rate=\(sampleRate)"
            )
        )
    }

    enum CodingKeys: String, CodingKey {
        case realtimeInput = "realtime_input"
    }
}

/// Wrapper for sending video/image data to the Gemini Live API.
public struct RealtimeVideoInput: Codable, Sendable {
    public let realtimeInput: RealtimeVideoPayload

    public init(jpegData: Data) {
        self.realtimeInput = RealtimeVideoPayload(
            video: BlobData(
                data: jpegData.base64EncodedString(),
                mimeType: "image/jpeg"
            )
        )
    }

    enum CodingKeys: String, CodingKey {
        case realtimeInput = "realtime_input"
    }
}

public struct RealtimeInputPayload: Codable, Sendable {
    public let audio: BlobData
}

public struct RealtimeVideoPayload: Codable, Sendable {
    public let video: BlobData
}

public struct BlobData: Codable, Sendable {
    public let data: String // base64 encoded
    public let mimeType: String

    enum CodingKeys: String, CodingKey {
        case data
        case mimeType = "mime_type"
    }
}
