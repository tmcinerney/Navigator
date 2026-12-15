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
        self.stateStream = AsyncStream(bufferingPolicy: .bufferingNewest(16)) { stateCont = $0 }
        self.stateContinuation = stateCont

        var msgCont: AsyncStream<Result<String, Error>>.Continuation!
        self.messageStream = AsyncStream { msgCont = $0 }
        self.messageContinuation = msgCont
    }

    /// Connect to the Gemini Live API with an API key.
    public func connect(apiKey: String, model: String = "gemini-3.1-flash-live-preview") throws {
        var request = Self.geminiRequest(apiKey: apiKey)
        closeConnection()

        // Create fresh message stream for this connection attempt
        var msgCont: AsyncStream<Result<String, Error>>.Continuation!
        self.messageStream = AsyncStream { msgCont = $0 }
        self.messageContinuation = msgCont

        stateContinuation.yield(.connecting)

        request.timeoutInterval = 30

        let task = session.webSocketTask(with: request)
        webSocketTask = task
        task.resume()
        print("[WebSocket] Connection initiated to Gemini Live API")

        stateContinuation.yield(.connected)
        startReceiveLoop(task)
        startPingLoop(task)
    }

    static func geminiRequest(apiKey: String) -> URLRequest {
        let url = URL(string: "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent")!
        var request = URLRequest(url: url)
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        return request
    }

    /// Connect to the Gemini Live API via Vertex AI with a Bearer token.
    public func connectVertexAI(token: String, projectId: String, region: String = "us-central1", model: String = "gemini-3.1-flash-live-preview") throws {
        let urlString = "wss://\(region)-aiplatform.googleapis.com/ws/google.cloud.aiplatform.v1beta1.LlmBidirectionalStreamingService.BidiGenerateContent"
        guard let url = URL(string: urlString) else {
            throw GeminiLiveError.connectionFailed("Invalid URL")
        }
        closeConnection()

        // Create fresh message stream for this connection attempt
        var msgCont: AsyncStream<Result<String, Error>>.Continuation!
        self.messageStream = AsyncStream { msgCont = $0 }
        self.messageContinuation = msgCont

        stateContinuation.yield(.connecting)

        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let task = session.webSocketTask(with: request)
        webSocketTask = task
        task.resume()

        stateContinuation.yield(.connected)
        startReceiveLoop(task)
        startPingLoop(task)
    }

    /// Send a JSON-encodable message over the WebSocket.
    public func send<T: Encodable>(_ message: T) async throws {
        let encoder = JSONEncoder()
        let data = try encoder.encode(message)
        guard let jsonString = String(data: data, encoding: .utf8) else {
            throw GeminiLiveError.connectionFailed("Failed to encode message")
        }
        try await webSocketTask?.send(.string(jsonString))
    }

    /// Send raw string data over the WebSocket.
    public func sendRaw(_ text: String) async throws {
        try await webSocketTask?.send(.string(text))
    }

    /// Disconnect the WebSocket.
    public func disconnect() {
        closeConnection()
        stateContinuation.yield(.disconnected)
    }

    // MARK: - Private

    private func closeConnection() {
        pingTask?.cancel()
        pingTask = nil
        webSocketTask?.cancel(with: .goingAway, reason: nil)
        webSocketTask = nil
        messageContinuation.finish()
    }

    private func failConnection(_ task: URLSessionWebSocketTask, error: Error) {
        guard webSocketTask === task else { return }
        stateContinuation.yield(.disconnectedWithError(error.localizedDescription))
        messageContinuation.yield(.failure(error))
        closeConnection()
    }

    private func startReceiveLoop(_ task: URLSessionWebSocketTask) {
        let msgCont = messageContinuation
        Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let message = try await task.receive()
                    switch message {
                    case .string(let text):
                        msgCont.yield(.success(text))
                    case .data(let data):
                        if let text = String(data: data, encoding: .utf8) {
                            msgCont.yield(.success(text))
                        }
                    @unknown default:
                        break
                    }
                } catch {
                    await self?.failConnection(task, error: error)
                    break
                }
            }
        }
    }

    /// Ping every 15 seconds to keep the connection alive.
    private func startPingLoop(_ task: URLSessionWebSocketTask) {
        pingTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: 15_000_000_000)
                } catch {
                    break
                }
                task.sendPing { error in
                    if let error {
                        Task { [weak self] in
                            await self?.failConnection(task, error: error)
                        }
                    }
                }
            }
        }
    }
}
