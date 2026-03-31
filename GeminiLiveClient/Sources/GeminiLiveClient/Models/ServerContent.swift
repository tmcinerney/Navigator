import Foundation

// MARK: - Server Response (received from server)

/// Top-level server response. The API sends different message types;
/// we use optional fields and check which is populated.
public struct ServerResponse: Codable, Sendable {
    public let serverContent: ServerContentData?
    public let toolCall: ToolCallData?
    public let goAway: GoAwayData?
    public let sessionResumptionUpdate: SessionResumptionData?
    public let setupComplete: SetupCompleteData?

    // AIDEV-NOTE: No CodingKeys — Gemini API uses camelCase which matches Swift property names
}

public struct SetupCompleteData: Codable, Sendable {}

public struct ServerContentData: Codable, Sendable {
    public let modelTurn: ModelTurn?
    public let inputTranscription: TranscriptionData?
    public let outputTranscription: TranscriptionData?
    public let turnComplete: Bool?
    public let interrupted: Bool?
    // AIDEV-NOTE: generationComplete signals end of model output. Functionally equivalent
    // to turnComplete for our purposes — resets isNaviSpeaking so mic resumes.
    public let generationComplete: Bool?

    // AIDEV-NOTE: No CodingKeys — API uses camelCase
}

public struct ModelTurn: Codable, Sendable {
    public let parts: [ModelPart]
}

public struct ModelPart: Codable, Sendable {
    public let text: String?
    public let inlineData: InlineData?

    // AIDEV-NOTE: No CodingKeys — API uses camelCase
}

public struct InlineData: Codable, Sendable {
    public let data: String // base64 encoded PCM audio
    public let mimeType: String?

    // AIDEV-NOTE: No CodingKeys — API uses camelCase
}

public struct TranscriptionData: Codable, Sendable {
    public let text: String?
}

public struct GoAwayData: Codable, Sendable {
    public let timeLeft: String?

    // AIDEV-NOTE: No CodingKeys — API uses camelCase
}

public struct SessionResumptionData: Codable, Sendable {
    public let newHandle: String?
    public let resumable: Bool?
}

public struct ToolCallData: Codable, Sendable {
    public let functionCalls: [FunctionCall]?

    // AIDEV-NOTE: No CodingKeys — API uses camelCase
}

public struct FunctionCall: Codable, Sendable {
    public let name: String
    public let id: String?
    public let args: [String: String]?
}
