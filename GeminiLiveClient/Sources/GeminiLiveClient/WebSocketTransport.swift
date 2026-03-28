import Foundation

/// Manages the WebSocket connection to the Gemini Live API.
/// Thread-safe via actor isolation.
public actor WebSocketTransport {
    private var webSocketTask: URLSessionWebSocketTask?
    private let session: URLSession
    private var pingTask: Task<Void, Never>?

    private var stateStream: AsyncStream<ConnectionState>
    private var stateContinuation: AsyncStream<ConnectionState>.Continuation

    // AIDEV-NOTE: messageStream and messageContinuation are recreated in each connect() call.
    // After a disconnect, messageContinuation.finish() permanently kills the stream. Reusing
    // a finished stream on retry would silently drop all messages.
    private var messageStream: AsyncStream<Result<String, Error>>
    private var messageContinuation: AsyncStream<Result<String, Error>>.Continuation

    public var connectionState: AsyncStream<ConnectionState> { stateStream }
    public var messages: AsyncStream<Result<String, Error>> { messageStream }

    public init() {
        self.session = URLSession(configuration: .default)

        var stateCont: AsyncStream<ConnectionState>.Continuation!
        self.stateStream = AsyncStream { stateCont = $0 }
        self.stateContinuation = stateCont

        var msgCont: AsyncStream<Result<String, Error>>.Continuation!
        self.messageStream = AsyncStream { msgCont = $0 }
        self.messageContinuation = msgCont
    }

    /// Connect to the Gemini Live API with an API key.
    public func connect(apiKey: String, model: String = "gemini-3.1-flash-live-preview") throws {
        let urlString = "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent?key=\(apiKey)"
        guard let url = URL(string: urlString) else {
            throw GeminiLiveError.connectionFailed("Invalid URL")
        }

        // Create fresh message stream for this connection attempt
        var msgCont: AsyncStream<Result<String, Error>>.Continuation!
        self.messageStream = AsyncStream { msgCont = $0 }
        self.messageContinuation = msgCont

        stateContinuation.yield(.connecting)

        var request = URLRequest(url: url)
        request.timeoutInterval = 30

        webSocketTask = session.webSocketTask(with: request)
        webSocketTask?.resume()
        print("[WebSocket] Connection initiated to Gemini Live API")

        stateContinuation.yield(.connected)
        startReceiveLoop()
        startPingLoop()
    }

    /// Connect to the Gemini Live API via Vertex AI with a Bearer token.
    public func connectVertexAI(token: String, projectId: String, region: String = "us-central1", model: String = "gemini-3.1-flash-live-preview") throws {
        let urlString = "wss://\(region)-aiplatform.googleapis.com/ws/google.cloud.aiplatform.v1beta1.LlmBidirectionalStreamingService.BidiGenerateContent"
        guard let url = URL(string: urlString) else {
            throw GeminiLiveError.connectionFailed("Invalid URL")
        }

        // Create fresh message stream for this connection attempt
        var msgCont: AsyncStream<Result<String, Error>>.Continuation!
        self.messageStream = AsyncStream { msgCont = $0 }
        self.messageContinuation = msgCont

        stateContinuation.yield(.connecting)

        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        webSocketTask = session.webSocketTask(with: request)
        webSocketTask?.resume()

        stateContinuation.yield(.connected)
        startReceiveLoop()
        startPingLoop()
    }

    /// Send a JSON-encodable message over the WebSocket.
    public func send<T: Encodable>(_ message: T) async throws {
        let encoder = JSONEncoder()
        let data = try encoder.encode(message)
        guard let jsonString = String(data: data, encoding: .utf8) else {
            throw GeminiLiveError.connectionFailed("Failed to encode message")
        }
        if data.count < 500 {
            print("[WebSocket] Sending: \(jsonString.prefix(200))")
        } else {
            print("[WebSocket] Sending \(data.count) bytes")
        }
        try await webSocketTask?.send(.string(jsonString))
    }

    /// Send raw string data over the WebSocket.
    public func sendRaw(_ text: String) async throws {
        try await webSocketTask?.send(.string(text))
    }

    /// Disconnect the WebSocket.
    public func disconnect() {
        pingTask?.cancel()
        pingTask = nil
        webSocketTask?.cancel(with: .goingAway, reason: nil)
        webSocketTask = nil
        stateContinuation.yield(.disconnected)
    }

    // MARK: - Private

    private func startReceiveLoop() {
        // AIDEV-NOTE: Capture continuations as local lets so the Task closure doesn't
        // need actor isolation to access them (they became var to support reconnection).
        let msgCont = self.messageContinuation
        let stateCont = self.stateContinuation
        Task { [weak self] in
            guard let self else { return }
            while let task = await self.webSocketTask {
                do {
                    let message = try await task.receive()
                    switch message {
                    case .string(let text):
                        print("[WebSocket] Received: \(text.prefix(200))")
                        msgCont.yield(.success(text))
                    case .data(let data):
                        if let text = String(data: data, encoding: .utf8) {
                            print("[WebSocket] Received data: \(text.prefix(200))")
                            msgCont.yield(.success(text))
                        }
                    @unknown default:
                        break
                    }
                } catch {
                    print("[WebSocket] Receive error: \(error.localizedDescription)")
                    stateCont.yield(.disconnectedWithError(error.localizedDescription))
                    msgCont.yield(.failure(error))
                    // AIDEV-NOTE: Finish the stream so SessionManager's for-await loop can exit
                    // cleanly instead of hanging forever waiting for messages that won't come.
                    msgCont.finish()
                    break
                }
            }
        }
    }

    /// Ping every 15 seconds to keep the connection alive.
    /// URLSessionWebSocketTask can drop connections silently without this.
    private func startPingLoop() {
        let stateCont = self.stateContinuation
        pingTask?.cancel()
        pingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000) // 15 seconds
                guard let self else { break }
                await self.webSocketTask?.sendPing { error in
                    if let error {
                        stateCont.yield(
                            .disconnectedWithError("Ping failed: \(error.localizedDescription)")
                        )
                    }
                }
            }
        }
    }
}
