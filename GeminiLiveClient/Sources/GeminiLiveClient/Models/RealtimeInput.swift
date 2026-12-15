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

    // AIDEV-NOTE: No CodingKeys — Gemini API uses camelCase which matches Swift property names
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

    // AIDEV-NOTE: No CodingKeys — API uses camelCase
}

/// Wrapper for sending text to the Gemini Live API via realtimeInput.
/// AIDEV-NOTE: gemini-3.1+ supports realtimeInput.text for mid-session text.
/// clientContent is restricted to initial history seeding only on 3.1.
public struct RealtimeTextInput: Codable, Sendable {
    public let realtimeInput: RealtimeTextPayload

    public init(text: String) {
        self.realtimeInput = RealtimeTextPayload(text: text)
    }
}

public struct RealtimeTextPayload: Codable, Sendable {
    public let text: String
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

    // AIDEV-NOTE: No CodingKeys — API uses camelCase
}

/// Gemini 4 Live mid-session preamble update.
public struct ContextUpdateMessage: Encodable, Sendable {
    public let contextUpdate: ContextUpdate

    public init(systemInstruction: String) {
        contextUpdate = ContextUpdate(
            systemInstruction: ContentMessage(parts: [ContentPart(text: systemInstruction)])
        )
    }
}

public struct ContextUpdate: Encodable, Sendable {
    public let systemInstruction: ContentMessage
}

// MARK: - Client Content Message (text turns sent to server)

/// Sends a text message to the model during a live session.
/// Used for greeting prompts, screen sharing context, etc.
public struct ClientContentMessage: Codable, Sendable {
    public let clientContent: ClientContent

    public init(text: String, role: String = "user") {
        self.clientContent = ClientContent(
            turns: [Turn(role: role, parts: [ContentPart(text: text)])],
            turnComplete: true
        )
    }

    // AIDEV-NOTE: No CodingKeys — Gemini API uses camelCase
}

public struct ClientContent: Codable, Sendable {
    public let turns: [Turn]
    public let turnComplete: Bool
}

public struct Turn: Codable, Sendable {
    public let role: String
    public let parts: [ContentPart]
}
