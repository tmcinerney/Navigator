import Foundation

// MARK: - Setup Message (sent to server)

/// Top-level setup message sent as the first WebSocket message.
public struct SetupMessage: Codable, Sendable {
    public let setup: SetupConfig

    public init(setup: SetupConfig) {
        self.setup = setup
    }
}

public struct SetupConfig: Codable, Sendable {
    public let model: String
    public let generationConfig: GenerationConfig?
    public let systemInstruction: ContentMessage?
    public let realtimeInputConfig: RealtimeInputConfig?
    public let inputAudioTranscription: TranscriptionConfig?
    public let outputAudioTranscription: TranscriptionConfig?
    public let contextWindowCompression: ContextWindowCompressionConfig?
    // AIDEV-NOTE: sessionResumption is sent on reconnect to resume a previous session.
    // The handle comes from sessionResumptionUpdate events received during the session.
    public let sessionResumption: SessionResumptionConfig?

    public init(
        model: String,
        generationConfig: GenerationConfig? = nil,
        systemInstruction: ContentMessage? = nil,
        realtimeInputConfig: RealtimeInputConfig? = nil,
        inputAudioTranscription: TranscriptionConfig? = nil,
        outputAudioTranscription: TranscriptionConfig? = nil,
        contextWindowCompression: ContextWindowCompressionConfig? = nil,
        sessionResumption: SessionResumptionConfig? = nil
    ) {
        self.model = model
        self.generationConfig = generationConfig
        self.systemInstruction = systemInstruction
        self.realtimeInputConfig = realtimeInputConfig
        self.inputAudioTranscription = inputAudioTranscription
        self.outputAudioTranscription = outputAudioTranscription
        self.contextWindowCompression = contextWindowCompression
        self.sessionResumption = sessionResumption
    }

    // AIDEV-NOTE: No CodingKeys needed — Gemini API uses camelCase which matches Swift property names
}

public struct GenerationConfig: Codable, Sendable {
    public let responseModalities: [String]
    public let speechConfig: SpeechConfig?

    public init(responseModalities: [String], speechConfig: SpeechConfig? = nil) {
        self.responseModalities = responseModalities
        self.speechConfig = speechConfig
    }

    // AIDEV-NOTE: No CodingKeys — API uses camelCase
}

public struct SpeechConfig: Codable, Sendable {
    public let voiceConfig: VoiceConfig

    public init(voiceConfig: VoiceConfig) {
        self.voiceConfig = voiceConfig
    }

    // AIDEV-NOTE: No CodingKeys — API uses camelCase
    // AIDEV-NOTE: Do NOT add languageCode here. Native audio models (gemini-3.x+)
    // reject connections when languageCode is set in speechConfig. Language is
    // controlled via system instructions instead.
}

public struct VoiceConfig: Codable, Sendable {
    public let prebuiltVoiceConfig: PrebuiltVoiceConfig

    public init(prebuiltVoiceConfig: PrebuiltVoiceConfig) {
        self.prebuiltVoiceConfig = prebuiltVoiceConfig
    }

    // AIDEV-NOTE: No CodingKeys — API uses camelCase
}

public struct PrebuiltVoiceConfig: Codable, Sendable {
    public let voiceName: String

    public init(voiceName: String) {
        self.voiceName = voiceName
    }

    // AIDEV-NOTE: No CodingKeys — API uses camelCase
}

public struct ContentMessage: Codable, Sendable {
    public let parts: [ContentPart]

    public init(parts: [ContentPart]) {
        self.parts = parts
    }
}

public struct ContentPart: Codable, Sendable {
    public let text: String?

    public init(text: String) {
        self.text = text
    }
}

public struct RealtimeInputConfig: Codable, Sendable {
    public let turnCoverage: String?

    public init(turnCoverage: String? = nil) {
        self.turnCoverage = turnCoverage
    }

    // AIDEV-NOTE: No CodingKeys — API uses camelCase
}

public struct TranscriptionConfig: Codable, Sendable {
    // AIDEV-NOTE: This must remain an empty struct. The Gemini API rejects the connection
    // if unexpected fields are present. Language is controlled via system instructions.
    public init() {}
}

// MARK: - Context Window Compression

/// Configures automatic context pruning when the token window fills up.
/// Without this, audio-only sessions hit the 128k token limit at ~15 minutes.
public struct ContextWindowCompressionConfig: Codable, Sendable {
    public let triggerTokens: Int
    public let slidingWindow: SlidingWindow

    public init(triggerTokens: Int, slidingWindow: SlidingWindow) {
        self.triggerTokens = triggerTokens
        self.slidingWindow = slidingWindow
    }
}

public struct SlidingWindow: Codable, Sendable {
    public let targetTokens: Int

    public init(targetTokens: Int) {
        self.targetTokens = targetTokens
    }
}

// MARK: - Session Resumption

/// Sent in the setup message to resume a previous session after reconnection.
public struct SessionResumptionConfig: Codable, Sendable {
    public let handle: String

    public init(handle: String) {
        self.handle = handle
    }
}
