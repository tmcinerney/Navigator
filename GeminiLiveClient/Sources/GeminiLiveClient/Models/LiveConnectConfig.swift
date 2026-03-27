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

    public init(
        model: String,
        generationConfig: GenerationConfig? = nil,
        systemInstruction: ContentMessage? = nil,
        realtimeInputConfig: RealtimeInputConfig? = nil,
        inputAudioTranscription: TranscriptionConfig? = nil,
        outputAudioTranscription: TranscriptionConfig? = nil
    ) {
        self.model = model
        self.generationConfig = generationConfig
        self.systemInstruction = systemInstruction
        self.realtimeInputConfig = realtimeInputConfig
        self.inputAudioTranscription = inputAudioTranscription
        self.outputAudioTranscription = outputAudioTranscription
    }

    enum CodingKeys: String, CodingKey {
        case model
        case generationConfig = "generation_config"
        case systemInstruction = "system_instruction"
        case realtimeInputConfig = "realtime_input_config"
        case inputAudioTranscription = "input_audio_transcription"
        case outputAudioTranscription = "output_audio_transcription"
    }
}

public struct GenerationConfig: Codable, Sendable {
    public let responseModalities: [String]
    public let speechConfig: SpeechConfig?

    public init(responseModalities: [String], speechConfig: SpeechConfig? = nil) {
        self.responseModalities = responseModalities
        self.speechConfig = speechConfig
    }

    enum CodingKeys: String, CodingKey {
        case responseModalities = "response_modalities"
        case speechConfig = "speech_config"
    }
}

public struct SpeechConfig: Codable, Sendable {
    public let voiceConfig: VoiceConfig

    public init(voiceConfig: VoiceConfig) {
        self.voiceConfig = voiceConfig
    }

    enum CodingKeys: String, CodingKey {
        case voiceConfig = "voice_config"
    }
}

public struct VoiceConfig: Codable, Sendable {
    public let prebuiltVoiceConfig: PrebuiltVoiceConfig

    public init(prebuiltVoiceConfig: PrebuiltVoiceConfig) {
        self.prebuiltVoiceConfig = prebuiltVoiceConfig
    }

    enum CodingKeys: String, CodingKey {
        case prebuiltVoiceConfig = "prebuilt_voice_config"
    }
}

public struct PrebuiltVoiceConfig: Codable, Sendable {
    public let voiceName: String

    public init(voiceName: String) {
        self.voiceName = voiceName
    }

    enum CodingKeys: String, CodingKey {
        case voiceName = "voice_name"
    }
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

    enum CodingKeys: String, CodingKey {
        case turnCoverage = "turn_coverage"
    }
}

public struct TranscriptionConfig: Codable, Sendable {
    public init() {}
}
