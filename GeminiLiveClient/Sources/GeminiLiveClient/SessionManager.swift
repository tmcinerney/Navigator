import Foundation

/// Manages the Gemini Live session lifecycle: connect, send setup, process events,
/// and track session timing for rotation.
public actor SessionManager {

    private let transport: WebSocketTransport
    private let eventHandler: EventHandler
    private var sessionStartTime: Date?
    private var isVideoActive: Bool = false

    private let eventStream: AsyncStream<GeminiEvent>
    private let eventContinuation: AsyncStream<GeminiEvent>.Continuation

    /// Stream of parsed events from the Gemini Live session.
    public var events: AsyncStream<GeminiEvent> { eventStream }

    /// Time remaining in the current session (seconds).
    public var timeRemaining: TimeInterval {
        guard let start = sessionStartTime else { return 0 }
        let limit: TimeInterval = isVideoActive ? 120 : 900 // 2min or 15min
        let elapsed = Date().timeIntervalSince(start)
        return max(0, limit - elapsed)
    }

    public init() {
        self.transport = WebSocketTransport()
        self.eventHandler = EventHandler()

        var cont: AsyncStream<GeminiEvent>.Continuation!
        self.eventStream = AsyncStream { cont = $0 }
        self.eventContinuation = cont
    }

    /// Start a session with the Gemini Live API using an API key.
    // AIDEV-NOTE: No language parameter here. Native audio models (gemini-3.x+)
    // reject speechConfig.languageCode. Language is controlled via system instructions.
    public func start(
        apiKey: String,
        model: String = "gemini-3.1-flash-live-preview",
        voiceName: String = "Puck",
        systemInstruction: String
    ) async throws {
        try await transport.connect(apiKey: apiKey, model: model)

        // Send setup message
        let setup = SetupMessage(
            setup: SetupConfig(
                model: "models/\(model)",
                generationConfig: GenerationConfig(
                    responseModalities: ["AUDIO"],
                    speechConfig: SpeechConfig(
                        voiceConfig: VoiceConfig(
                            prebuiltVoiceConfig: PrebuiltVoiceConfig(voiceName: voiceName)
                        )
                    )
                ),
                systemInstruction: ContentMessage(
                    parts: [ContentPart(text: systemInstruction)]
                ),
                realtimeInputConfig: RealtimeInputConfig(
                    turnCoverage: "TURN_INCLUDES_ONLY_ACTIVITY"
                ),
                inputAudioTranscription: TranscriptionConfig(),
                outputAudioTranscription: TranscriptionConfig()
            )
        )

        print("[SessionManager] Sending setup message...")
        try await transport.send(setup)
        print("[SessionManager] Setup sent, starting message processing")
        sessionStartTime = Date()

        // Start processing incoming messages
        startMessageProcessing()
    }

    /// Send audio data (PCM Int16, 16kHz mono).
    public func sendAudio(_ data: Data) async throws {
        let input = RealtimeAudioInput(audioData: data, sampleRate: 16000)
        try await transport.send(input)
    }

    /// Send a screen capture frame (JPEG).
    public func sendVideo(_ jpegData: Data) async throws {
        let input = RealtimeVideoInput(jpegData: jpegData)
        try await transport.send(input)
        if !isVideoActive {
            isVideoActive = true
            // Reset session start since video changes the time limit
            sessionStartTime = Date()
        }
    }

    /// Stop the current session.
    public func stop() async {
        await transport.disconnect()
        sessionStartTime = nil
        isVideoActive = false
    }

    // MARK: - Private

    private func startMessageProcessing() {
        Task { [weak self] in
            guard let self else { return }
            let messages = await self.transport.messages
            for await result in messages {
                switch result {
                case .success(let jsonString):
                    let events = self.eventHandler.parse(jsonString)
                    print("[SessionManager] Parsed \(events.count) event(s) from message")
                    for event in events {
                        self.eventContinuation.yield(event)
                    }
                case .failure(let error):
                    print("[SessionManager] Message processing error: \(error.localizedDescription)")
                    self.eventContinuation.yield(
                        .error(.connectionFailed(error.localizedDescription))
                    )
                }
            }
            // AIDEV-NOTE: Finish the event stream when message processing ends so
            // AppCoordinator's for-await loop exits cleanly.
            self.eventContinuation.finish()
        }
    }
}
