import Foundation

/// Manages the Gemini Live session lifecycle: connect, send setup, process events,
/// and track session timing for rotation.
public actor SessionManager {

    private let transport: WebSocketTransport
    private let eventHandler: EventHandler
    private var sessionStartTime: Date?
    private var isVideoActive: Bool = false

    // AIDEV-NOTE: eventStream and eventContinuation are recreated in each start() call,
    // same pattern as WebSocketTransport. After disconnect, eventContinuation.finish()
    // permanently kills the stream — reusing it on retry would silently drop all events.
    private var eventStream: AsyncStream<GeminiEvent>
    private var eventContinuation: AsyncStream<GeminiEvent>.Continuation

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
        // Create fresh event stream for this session
        var cont: AsyncStream<GeminiEvent>.Continuation!
        self.eventStream = AsyncStream { cont = $0 }
        self.eventContinuation = cont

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
                // AIDEV-NOTE: No realtimeInputConfig override. Gemini 3.1 defaults to
                // turnCoverage=TURN_INCLUDES_AUDIO_ACTIVITY_AND_ALL_VIDEO which works best.
                // Previously overriding to TURN_INCLUDES_ONLY_ACTIVITY caused issues.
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

    /// Send a text message to the model during the session.
    /// Used for greeting prompts, screen context, etc.
    /// AIDEV-NOTE: Uses clientContent — only works for initial history seeding on 3.1+.
    /// For mid-session text, use sendRealtimeText() instead.
    public func sendText(_ text: String) async throws {
        let message = ClientContentMessage(text: text)
        try await transport.send(message)
    }

    /// Send text via realtimeInput (mid-session safe on gemini-3.1+).
    /// Used for OCR text context alongside screen frames.
    public func sendRealtimeText(_ text: String) async throws {
        let input = RealtimeTextInput(text: text)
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
        // AIDEV-NOTE: Capture continuation as local let so the Task closure doesn't
        // need actor isolation to access it (it became var to support reconnection).
        let eventCont = self.eventContinuation
        Task { [weak self] in
            guard let self else { return }
            let messages = await self.transport.messages
            for await result in messages {
                switch result {
                case .success(let jsonString):
                    let events = self.eventHandler.parse(jsonString)
                    print("[SessionManager] Parsed \(events.count) event(s) from message")
                    for event in events {
                        eventCont.yield(event)
                    }
                case .failure(let error):
                    print("[SessionManager] Message processing error: \(error.localizedDescription)")
                    eventCont.yield(
                        .error(.connectionFailed(error.localizedDescription))
                    )
                }
            }
            // AIDEV-NOTE: Finish the event stream when message processing ends so
            // AppCoordinator's for-await loop exits cleanly.
            eventCont.finish()
        }
    }
}
