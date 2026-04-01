import Foundation

/// Manages the Gemini Live session lifecycle: connect, send setup, process events,
/// and track session timing for rotation.
public actor SessionManager {

    private var transport: WebSocketTransport
    private let eventHandler: EventHandler
    private var sessionStartTime: Date?
    private var isVideoActive: Bool = false

    // AIDEV-NOTE: eventStream and eventContinuation are recreated in each start() call,
    // same pattern as WebSocketTransport. After disconnect, eventContinuation.finish()
    // permanently kills the stream — reusing it on retry would silently drop all events.
    private var eventStream: AsyncStream<GeminiEvent>
    private var eventContinuation: AsyncStream<GeminiEvent>.Continuation

    // AIDEV-NOTE: Session resumption state. The server sends sessionResumptionUpdate events
    // with rolling handles throughout the session. We store the latest one so we can
    // reconnect seamlessly when goAway fires.
    public private(set) var latestResumptionHandle: String?
    private var storedApiKey: String?
    private var storedModel: String?
    private var storedSetupConfig: SetupConfig?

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

        // Store connection params for reconnection
        self.storedApiKey = apiKey
        self.storedModel = model

        try await transport.connect(apiKey: apiKey, model: model)

        // Build setup config — includes compression to prevent context overflow at ~15min
        // AIDEV-NOTE: triggerTokens=100000 / targetTokens=50000 means the server prunes
        // oldest turns when hitting ~100k tokens, sliding down to ~50k. This preserves
        // system instructions and recent conversation while allowing unlimited session length.
        let config = SetupConfig(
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
            // AIDEV-NOTE: TURN_INCLUDES_ONLY_ACTIVITY means video frames update the model's
            // visual context silently without triggering a response. The model only responds
            // when it detects audio activity (user speaking). Without this, the default
            // TURN_INCLUDES_AUDIO_ACTIVITY_AND_ALL_VIDEO causes the model to respond to
            // every video frame, creating a loop of unwanted "anything else?" prompts.
            realtimeInputConfig: RealtimeInputConfig(
                turnCoverage: "TURN_INCLUDES_ONLY_ACTIVITY"
            ),
            inputAudioTranscription: TranscriptionConfig(),
            outputAudioTranscription: TranscriptionConfig(),
            contextWindowCompression: ContextWindowCompressionConfig(
                triggerTokens: 100_000,
                slidingWindow: SlidingWindow(targetTokens: 50_000)
            )
        )
        self.storedSetupConfig = config

        let setup = SetupMessage(setup: config)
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

    /// Update the stored resumption handle (called by AppCoordinator on receiving the event).
    private var handleUpdateCount = 0
    public func storeResumptionHandle(_ handle: String) {
        self.latestResumptionHandle = handle
        handleUpdateCount += 1
        // AIDEV-NOTE: Handles arrive every few seconds — only log first and every 30th
        if handleUpdateCount == 1 || handleUpdateCount % 30 == 0 {
            print("[SessionManager] Resumption handle #\(handleUpdateCount): \(handle.prefix(12))...")
        }
    }

    /// Reconnect using a stored resumption handle. Creates a new WebSocket and sends
    /// setup with the session resumption config so the server restores context.
    /// Returns a new event stream that the caller should iterate.
    public func reconnect() async throws {
        guard let apiKey = storedApiKey,
              let model = storedModel,
              let baseConfig = storedSetupConfig,
              let handle = latestResumptionHandle else {
            throw GeminiLiveError.connectionFailed("Missing reconnection state (no API key, config, or resumption handle)")
        }

        print("[SessionManager] Reconnecting with resumption handle: \(handle.prefix(12))...")

        // Tear down old transport
        await transport.disconnect()

        // Create fresh transport and event stream
        self.transport = WebSocketTransport()

        var cont: AsyncStream<GeminiEvent>.Continuation!
        self.eventStream = AsyncStream { cont = $0 }
        self.eventContinuation = cont

        try await transport.connect(apiKey: apiKey, model: model)

        // Rebuild setup with resumption handle — reuses same model/voice/system config
        let resumeConfig = SetupConfig(
            model: baseConfig.model,
            generationConfig: baseConfig.generationConfig,
            systemInstruction: baseConfig.systemInstruction,
            realtimeInputConfig: baseConfig.realtimeInputConfig,
            inputAudioTranscription: baseConfig.inputAudioTranscription,
            outputAudioTranscription: baseConfig.outputAudioTranscription,
            contextWindowCompression: baseConfig.contextWindowCompression,
            sessionResumption: SessionResumptionConfig(handle: handle)
        )

        let setup = SetupMessage(setup: resumeConfig)
        try await transport.send(setup)
        print("[SessionManager] Reconnect setup sent with resumption handle")
        // AIDEV-NOTE: Invalidate handle after use — Gemini handles are single-use.
        // A new handle will arrive via sessionResumptionUpdate if the server accepts the resume.
        latestResumptionHandle = nil
        sessionStartTime = Date()

        // Start processing on the new transport
        startMessageProcessing()
    }

    /// Stop the current session.
    public func stop() async {
        await transport.disconnect()
        sessionStartTime = nil
        isVideoActive = false
        latestResumptionHandle = nil
        storedApiKey = nil
        storedModel = nil
        storedSetupConfig = nil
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
