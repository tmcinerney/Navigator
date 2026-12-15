import Foundation

/// Manages the Gemini Live session lifecycle: connect, send setup, process events,
/// and track session timing for rotation.
public actor SessionManager {

    private var transport: WebSocketTransport
    private let eventHandler: EventHandler
    private var sessionStartTime: Date?
    private var messageProcessingTask: Task<Void, Never>?
    private var connectionID = UUID()
    private var setupContinuation: CheckedContinuation<Void, Error>?
    private var setupTimeoutTask: Task<Void, Never>?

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
        let limit: TimeInterval = 600 // Connections are periodically rotated, even with compression.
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
        model: String = "gemini-4-live",
        voiceName: String = "Puck",
        systemInstruction: String
    ) async throws {
        finishSetup(.failure(GeminiLiveError.connectionFailed("Session replaced")))
        messageProcessingTask?.cancel()
        eventContinuation.finish()
        connectionID = UUID()
        let id = connectionID
        latestResumptionHandle = nil
        sessionStartTime = nil
        await transport.disconnect()
        guard connectionID == id else { throw CancellationError() }
        transport = WebSocketTransport()
        var cont: AsyncStream<GeminiEvent>.Continuation!
        self.eventStream = AsyncStream { cont = $0 }
        self.eventContinuation = cont

        // Store connection params for reconnection
        self.storedApiKey = apiKey
        self.storedModel = model

        try await transport.connect(apiKey: apiKey, model: model)
        guard connectionID == id else { throw CancellationError() }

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
            // Exclude video outside detected activity from the model's turn.
            realtimeInputConfig: RealtimeInputConfig(
                turnCoverage: "TURN_INCLUDES_ONLY_ACTIVITY"
            ),
            inputAudioTranscription: TranscriptionConfig(),
            outputAudioTranscription: TranscriptionConfig(),
            contextWindowCompression: ContextWindowCompressionConfig(
                triggerTokens: 100_000,
                slidingWindow: SlidingWindow(targetTokens: 50_000)
            ),
            sessionResumption: SessionResumptionConfig()
        )
        self.storedSetupConfig = config

        let setup = SetupMessage(setup: config)
        print("[SessionManager] Sending setup message...")
        do {
            try await transport.send(setup)
        } catch {
            if connectionID == id {
                eventContinuation.finish()
                await transport.disconnect()
            }
            throw error
        }
        guard connectionID == id else { throw CancellationError() }
        print("[SessionManager] Setup sent, starting message processing")
        // Do not report a connection until the server accepts the setup.
        try await waitForSetup()
        guard connectionID == id else { throw CancellationError() }
        sessionStartTime = Date()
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
    }

    /// Replace the system instruction with an ordered Gemini 4 Live context update.
    /// A successful return only means the local WebSocket send completed.
    public func updateSystemInstruction(_ instruction: String) async throws {
        guard sessionStartTime != nil else {
            throw GeminiLiveError.connectionFailed("Session is not connected")
        }
        try await transport.send(ContextUpdateMessage(systemInstruction: instruction))
    }

    func processResumptionUpdates(_ events: [GeminiEvent]) {
        for event in events {
            if case .sessionResumptionUpdate(let handle, let resumable) = event,
               resumable == true, let handle, !handle.isEmpty {
                latestResumptionHandle = handle
            }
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

        print("[SessionManager] Reconnecting with resumption handle")

        // Stop the old processor before replacing its transport and event stream.
        finishSetup(.failure(GeminiLiveError.connectionFailed("Session replaced")))
        connectionID = UUID()
        let id = connectionID
        messageProcessingTask?.cancel()
        eventContinuation.finish()
        sessionStartTime = nil
        await transport.disconnect()
        guard connectionID == id else { throw CancellationError() }

        // Create fresh transport and event stream
        self.transport = WebSocketTransport()

        var cont: AsyncStream<GeminiEvent>.Continuation!
        self.eventStream = AsyncStream { cont = $0 }
        self.eventContinuation = cont

        try await transport.connect(apiKey: apiKey, model: model)
        guard connectionID == id else { throw CancellationError() }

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
        do {
            try await transport.send(setup)
        } catch {
            if connectionID == id {
                eventContinuation.finish()
                await transport.disconnect()
            }
            throw error
        }
        guard connectionID == id else { throw CancellationError() }
        print("[SessionManager] Reconnect setup sent with resumption handle")
        // Keep the last valid handle until a newer resumable update replaces it.
        try await waitForSetup()
        guard connectionID == id else { throw CancellationError() }
        sessionStartTime = Date()
    }

    /// Stop the current session.
    public func stop() async {
        finishSetup(.failure(GeminiLiveError.connectionFailed("Session stopped")))
        connectionID = UUID()
        messageProcessingTask?.cancel()
        messageProcessingTask = nil
        eventContinuation.finish()
        sessionStartTime = nil
        latestResumptionHandle = nil
        storedApiKey = nil
        storedModel = nil
        storedSetupConfig = nil
        await transport.disconnect()
    }

    private func finishSetup(_ result: Result<Void, Error>) {
        setupTimeoutTask?.cancel()
        setupTimeoutTask = nil
        let continuation = setupContinuation
        setupContinuation = nil
        continuation?.resume(with: result)
    }

    private func waitForSetup() async throws {
        let id = connectionID
        do {
            try await withCheckedThrowingContinuation { continuation in
                setupContinuation = continuation
                startMessageProcessing()
                setupTimeoutTask = Task { [weak self] in
                    do {
                        try await Task.sleep(nanoseconds: 30_000_000_000)
                    } catch {
                        return
                    }
                    await self?.setupTimedOut(id: id)
                }
            }
        } catch {
            if connectionID == id {
                messageProcessingTask?.cancel()
                eventContinuation.finish()
                await transport.disconnect()
            }
            throw error
        }
    }
    private func setupTimedOut(id: UUID) {
        guard connectionID == id else { return }
        finishSetup(.failure(GeminiLiveError.connectionFailed("Timed out waiting for setup")))
    }

    private func processMessage(
        _ result: Result<String, Error>,
        id: UUID,
        continuation: AsyncStream<GeminiEvent>.Continuation
    ) -> Bool {
        guard connectionID == id else { return false }
        switch result {
        case .success(let jsonString):
            let events = eventHandler.parse(jsonString)
            // Store handles before publishing GoAway from the same message.
            processResumptionUpdates(events)
            for event in events {
                if case .setupComplete = event {
                    finishSetup(.success(()))
                } else if case .error(let error) = event {
                    finishSetup(.failure(error))
                }
            }
            for event in events {
                continuation.yield(event)
            }
        case .failure(let error):
            finishSetup(.failure(error))
            print("[SessionManager] Message processing error: \(error.localizedDescription)")
            continuation.yield(.error(.connectionFailed(error.localizedDescription)))
        }
        return true
    }

    private func messageStreamEnded(id: UUID) {
        guard connectionID == id else { return }
        finishSetup(.failure(GeminiLiveError.connectionFailed("Connection closed before setup completed")))
    }


    // MARK: - Private

    private func startMessageProcessing() {
        let eventCont = eventContinuation
        let transport = transport
        let id = connectionID
        messageProcessingTask = Task { [weak self] in
            let messages = await transport.messages
            for await result in messages {
                guard let self, !Task.isCancelled,
                      await self.processMessage(result, id: id, continuation: eventCont) else { break }
            }
            await self?.messageStreamEnded(id: id)
            eventCont.finish()
        }
    }
}
