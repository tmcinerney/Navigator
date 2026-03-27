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

    enum CodingKeys: String, CodingKey {
        case serverContent = "server_content"
        case toolCall = "tool_call"
        case goAway = "go_away"
        case sessionResumptionUpdate = "session_resumption_update"
        case setupComplete = "setup_complete"
    }
}

public struct SetupCompleteData: Codable, Sendable {}

public struct ServerContentData: Codable, Sendable {
    public let modelTurn: ModelTurn?
    public let inputTranscription: TranscriptionData?
    public let outputTranscription: TranscriptionData?
    public let turnComplete: Bool?
    public let interrupted: Bool?

    enum CodingKeys: String, CodingKey {
        case modelTurn = "model_turn"
        case inputTranscription = "input_transcription"
        case outputTranscription = "output_transcription"
        case turnComplete = "turn_complete"
        case interrupted
    }
}

public struct ModelTurn: Codable, Sendable {
    public let parts: [ModelPart]
}

public struct ModelPart: Codable, Sendable {
    public let text: String?
    public let inlineData: InlineData?

    enum CodingKeys: String, CodingKey {
        case text
        case inlineData = "inline_data"
    }
}

public struct InlineData: Codable, Sendable {
    public let data: String // base64 encoded PCM audio
    public let mimeType: String?

    enum CodingKeys: String, CodingKey {
        case data
        case mimeType = "mime_type"
    }
}

public struct TranscriptionData: Codable, Sendable {
    public let text: String?
}

public struct GoAwayData: Codable, Sendable {
    public let timeLeft: String?

    enum CodingKeys: String, CodingKey {
        case timeLeft = "time_left"
    }
}

public struct SessionResumptionData: Codable, Sendable {
    public let resumable: Bool?
}

public struct ToolCallData: Codable, Sendable {
    public let functionCalls: [FunctionCall]?

    enum CodingKeys: String, CodingKey {
        case functionCalls = "function_calls"
    }
}

public struct FunctionCall: Codable, Sendable {
    public let name: String
    public let id: String?
    public let args: [String: String]?
}
