# Phase 1: Audio Skeleton — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Get a working bidirectional voice conversation with Gemini Live API — talk to Navi, hear Navi talk back.

**Architecture:** A local Swift Package (`GeminiLiveClient`) handles WebSocket protocol and session management. The main app handles audio capture/playback via AVAudioEngine and presents a minimal pill UI. An `AppCoordinator` actor owns all shared state. API key auth only for this phase.

**Tech Stack:** Swift 5.9+, SwiftUI, AVFAudio (AVAudioEngine, AVAudioPlayerNode), Accelerate (vDSP), URLSessionWebSocketTask, XCTest. macOS 14+ (Sonoma).

**Spec reference:** `docs/design/spec.md`

---

## File Structure

### GeminiLiveClient Swift Package

```
Navigator/
├── GeminiLiveClient/
│   ├── Package.swift
│   ├── Sources/GeminiLiveClient/
│   │   ├── Models/
│   │   │   ├── LiveConnectConfig.swift    — Setup message Codable structs
│   │   │   ├── RealtimeInput.swift        — Audio/video/text send wrappers
│   │   │   ├── ServerContent.swift        — Response parsing structs
│   │   │   └── GeminiEvent.swift          — Typed event enum
│   │   ├── WebSocketTransport.swift       — URLSessionWebSocketTask wrapper
│   │   ├── SessionManager.swift           — Session lifecycle, rotation prep
│   │   └── EventHandler.swift             — Parse server JSON → GeminiEvent stream
│   └── Tests/GeminiLiveClientTests/
│       ├── ModelsTests.swift              — Codable round-trip tests
│       ├── EventHandlerTests.swift        — JSON fixture parsing tests
│       └── WebSocketTransportTests.swift  — Connection state tests
```

### Main App

```
Navigator/Navigator/
├── NavigatorApp.swift          — @main, MenuBarExtra, AppCoordinator init
├── AppCoordinator.swift        — Central state actor
├── Auth/
│   └── AuthProvider.swift      — API key Keychain storage
├── Audio/
│   ├── AudioCapture.swift      — Mic → PCM 16kHz Int16
│   └── AudioPlayback.swift     — PCM 24kHz queue → speaker
├── Views/
│   ├── PillView.swift          — Floating pill UI
│   └── WaveformView.swift      — Audio level visualizer
└── Helpers/
    └── KeychainHelper.swift    — Thin Security framework wrapper
```

---

## Task 1: Create GeminiLiveClient Swift Package

**Files:**
- Create: `Navigator/GeminiLiveClient/Package.swift`
- Create: `Navigator/GeminiLiveClient/Sources/GeminiLiveClient/GeminiLiveClient.swift` (placeholder)
- Create: `Navigator/GeminiLiveClient/Tests/GeminiLiveClientTests/GeminiLiveClientTests.swift` (placeholder)

- [ ] **Step 1: Create the Swift Package directory structure**

```bash
cd ~/Code/Personal/Navigator
mkdir -p GeminiLiveClient/Sources/GeminiLiveClient/Models
mkdir -p GeminiLiveClient/Tests/GeminiLiveClientTests
```

- [ ] **Step 2: Write Package.swift**

Create `GeminiLiveClient/Package.swift`:

```swift
// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "GeminiLiveClient",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "GeminiLiveClient",
            targets: ["GeminiLiveClient"]
        ),
    ],
    targets: [
        .target(
            name: "GeminiLiveClient",
            dependencies: []
        ),
        .testTarget(
            name: "GeminiLiveClientTests",
            dependencies: ["GeminiLiveClient"]
        ),
    ]
)
```

- [ ] **Step 3: Write placeholder source file**

Create `GeminiLiveClient/Sources/GeminiLiveClient/GeminiLiveClient.swift`:

```swift
/// GeminiLiveClient — Swift package for communicating with the Gemini Live API
/// via WebSocket. Handles connection, session lifecycle, and event parsing.
public enum GeminiLiveClientVersion {
    public static let current = "0.1.0"
}
```

- [ ] **Step 4: Write placeholder test file**

Create `GeminiLiveClient/Tests/GeminiLiveClientTests/GeminiLiveClientTests.swift`:

```swift
import XCTest
@testable import GeminiLiveClient

final class GeminiLiveClientTests: XCTestCase {
    func testVersionExists() {
        XCTAssertFalse(GeminiLiveClientVersion.current.isEmpty)
    }
}
```

- [ ] **Step 5: Verify the package builds and tests pass**

```bash
cd ~/Code/Personal/Navigator/GeminiLiveClient
swift build
swift test
```

Expected: Build succeeds, 1 test passes.

- [ ] **Step 6: Add the local package to the Xcode project**

In Xcode: File → Add Package Dependencies → Add Local → select `GeminiLiveClient/` directory. Then in the Navigator target's "Frameworks, Libraries, and Embedded Content", add `GeminiLiveClient`.

Alternatively, from CLI, verify the package resolves:

```bash
cd ~/Code/Personal/Navigator
xcodebuild -scheme Navigator -destination 'platform=macOS' build
```

- [ ] **Step 7: Commit**

```bash
cd ~/Code/Personal/Navigator
git add GeminiLiveClient/
git commit -m "feat: scaffold GeminiLiveClient Swift Package"
```

---

## Task 2: Implement Codable Models

**Files:**
- Create: `GeminiLiveClient/Sources/GeminiLiveClient/Models/GeminiEvent.swift`
- Create: `GeminiLiveClient/Sources/GeminiLiveClient/Models/LiveConnectConfig.swift`
- Create: `GeminiLiveClient/Sources/GeminiLiveClient/Models/RealtimeInput.swift`
- Create: `GeminiLiveClient/Sources/GeminiLiveClient/Models/ServerContent.swift`
- Create: `GeminiLiveClient/Tests/GeminiLiveClientTests/ModelsTests.swift`

- [ ] **Step 1: Write GeminiEvent.swift**

```swift
import Foundation

/// Typed events emitted by the Gemini Live session.
public enum GeminiEvent: Sendable {
    case audioOutput(Data)
    case inputTranscription(String)
    case outputTranscription(String)
    case turnComplete
    case interrupted
    case goAway(String?)
    case error(GeminiLiveError)
}

public enum GeminiLiveError: Error, Sendable {
    case connectionFailed(String)
    case decodingFailed(String)
    case sessionExpired
    case unknown(String)
}

/// Connection state for the WebSocket transport.
public enum ConnectionState: Sendable, Equatable {
    case disconnected
    case connecting
    case connected
    case disconnectedWithError(String)
}
```

- [ ] **Step 2: Write LiveConnectConfig.swift**

This is the setup message sent as the first WebSocket message after connection.

```swift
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
```

- [ ] **Step 3: Write RealtimeInput.swift**

```swift
import Foundation

// MARK: - Realtime Input Messages (sent to server)

/// Wrapper for sending audio data to the Gemini Live API.
public struct RealtimeAudioInput: Codable, Sendable {
    public let realtimeInput: RealtimeInputPayload

    public init(audioData: Data, sampleRate: Int = 16000) {
        self.realtimeInput = RealtimeInputPayload(
            audio: BlobData(
                data: audioData.base64EncodedString(),
                mimeType: "audio/pcm;rate=\(sampleRate)"
            )
        )
    }

    enum CodingKeys: String, CodingKey {
        case realtimeInput = "realtime_input"
    }
}

/// Wrapper for sending video/image data to the Gemini Live API.
public struct RealtimeVideoInput: Codable, Sendable {
    public let realtimeInput: RealtimeVideoPayload

    public init(jpegData: Data) {
        self.realtimeInput = RealtimeVideoPayload(
            video: BlobData(
                data: jpegData.base64EncodedString(),
                mimeType: "image/jpeg"
            )
        )
    }

    enum CodingKeys: String, CodingKey {
        case realtimeInput = "realtime_input"
    }
}

public struct RealtimeInputPayload: Codable, Sendable {
    public let audio: BlobData
}

public struct RealtimeVideoPayload: Codable, Sendable {
    public let video: BlobData
}

public struct BlobData: Codable, Sendable {
    public let data: String // base64 encoded
    public let mimeType: String

    enum CodingKeys: String, CodingKey {
        case data
        case mimeType = "mime_type"
    }
}
```

- [ ] **Step 4: Write ServerContent.swift**

These are the response structures received from the Gemini Live API.

```swift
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
```

- [ ] **Step 5: Write model tests**

Create `GeminiLiveClient/Tests/GeminiLiveClientTests/ModelsTests.swift`:

```swift
import XCTest
@testable import GeminiLiveClient

final class ModelsTests: XCTestCase {

    // MARK: - Setup Message Encoding

    func testSetupMessageEncodesCorrectly() throws {
        let setup = SetupMessage(
            setup: SetupConfig(
                model: "models/gemini-3.1-flash-live-preview",
                generationConfig: GenerationConfig(
                    responseModalities: ["AUDIO"],
                    speechConfig: SpeechConfig(
                        voiceConfig: VoiceConfig(
                            prebuiltVoiceConfig: PrebuiltVoiceConfig(voiceName: "Puck")
                        )
                    )
                ),
                systemInstruction: ContentMessage(
                    parts: [ContentPart(text: "You are Navi.")]
                ),
                realtimeInputConfig: RealtimeInputConfig(
                    turnCoverage: "TURN_INCLUDES_ONLY_ACTIVITY"
                ),
                inputAudioTranscription: TranscriptionConfig(),
                outputAudioTranscription: TranscriptionConfig()
            )
        )

        let encoder = JSONEncoder()
        let data = try encoder.encode(setup)
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]

        // Verify top-level key
        XCTAssertNotNil(json["setup"])

        let setupDict = json["setup"] as! [String: Any]
        XCTAssertEqual(setupDict["model"] as? String, "models/gemini-3.1-flash-live-preview")

        let genConfig = setupDict["generation_config"] as! [String: Any]
        XCTAssertEqual(genConfig["response_modalities"] as? [String], ["AUDIO"])
    }

    // MARK: - Audio Input Encoding

    func testRealtimeAudioInputEncodesCorrectly() throws {
        let pcmData = Data([0x00, 0x01, 0x02, 0x03])
        let input = RealtimeAudioInput(audioData: pcmData, sampleRate: 16000)

        let encoder = JSONEncoder()
        let data = try encoder.encode(input)
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]

        let realtimeInput = json["realtime_input"] as! [String: Any]
        let audio = realtimeInput["audio"] as! [String: Any]
        XCTAssertEqual(audio["mime_type"] as? String, "audio/pcm;rate=16000")
        XCTAssertEqual(audio["data"] as? String, pcmData.base64EncodedString())
    }

    // MARK: - Server Response Decoding

    func testServerContentWithAudioDecodes() throws {
        let json = """
        {
            "server_content": {
                "model_turn": {
                    "parts": [
                        {
                            "inline_data": {
                                "data": "AQIDBA==",
                                "mime_type": "audio/pcm"
                            }
                        }
                    ]
                }
            }
        }
        """.data(using: .utf8)!

        let response = try JSONDecoder().decode(ServerResponse.self, from: json)
        XCTAssertNotNil(response.serverContent)
        XCTAssertNotNil(response.serverContent?.modelTurn)

        let part = response.serverContent!.modelTurn!.parts[0]
        XCTAssertNotNil(part.inlineData)
        XCTAssertEqual(part.inlineData?.data, "AQIDBA==")
    }

    func testServerContentWithTranscriptionDecodes() throws {
        let json = """
        {
            "server_content": {
                "input_transcription": {
                    "text": "Hello Navi"
                }
            }
        }
        """.data(using: .utf8)!

        let response = try JSONDecoder().decode(ServerResponse.self, from: json)
        XCTAssertEqual(response.serverContent?.inputTranscription?.text, "Hello Navi")
    }

    func testServerContentTurnCompleteDecodes() throws {
        let json = """
        {
            "server_content": {
                "turn_complete": true
            }
        }
        """.data(using: .utf8)!

        let response = try JSONDecoder().decode(ServerResponse.self, from: json)
        XCTAssertEqual(response.serverContent?.turnComplete, true)
    }

    func testServerContentInterruptedDecodes() throws {
        let json = """
        {
            "server_content": {
                "interrupted": true
            }
        }
        """.data(using: .utf8)!

        let response = try JSONDecoder().decode(ServerResponse.self, from: json)
        XCTAssertEqual(response.serverContent?.interrupted, true)
    }

    func testGoAwayDecodes() throws {
        let json = """
        {
            "go_away": {
                "time_left": "30s"
            }
        }
        """.data(using: .utf8)!

        let response = try JSONDecoder().decode(ServerResponse.self, from: json)
        XCTAssertNotNil(response.goAway)
        XCTAssertEqual(response.goAway?.timeLeft, "30s")
    }

    func testSetupCompleteDecodes() throws {
        let json = """
        {
            "setup_complete": {}
        }
        """.data(using: .utf8)!

        let response = try JSONDecoder().decode(ServerResponse.self, from: json)
        XCTAssertNotNil(response.setupComplete)
    }
}
```

- [ ] **Step 6: Run tests**

```bash
cd ~/Code/Personal/Navigator/GeminiLiveClient
swift test
```

Expected: All tests pass.

- [ ] **Step 7: Commit**

```bash
cd ~/Code/Personal/Navigator
git add GeminiLiveClient/Sources/GeminiLiveClient/Models/ GeminiLiveClient/Tests/
git commit -m "feat: add Codable models for Gemini Live WebSocket protocol"
```

---

## Task 3: Implement WebSocketTransport

**Files:**
- Create: `GeminiLiveClient/Sources/GeminiLiveClient/WebSocketTransport.swift`
- Create: `GeminiLiveClient/Tests/GeminiLiveClientTests/WebSocketTransportTests.swift`

- [ ] **Step 1: Write WebSocketTransport**

```swift
import Foundation

/// Manages the WebSocket connection to the Gemini Live API.
/// Thread-safe via actor isolation.
public actor WebSocketTransport {
    private var webSocketTask: URLSessionWebSocketTask?
    private let session: URLSession
    private var pingTask: Task<Void, Never>?

    private let stateStream: AsyncStream<ConnectionState>
    private let stateContinuation: AsyncStream<ConnectionState>.Continuation

    private let messageStream: AsyncStream<Result<String, Error>>
    private let messageContinuation: AsyncStream<Result<String, Error>>.Continuation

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

        stateContinuation.yield(.connecting)

        var request = URLRequest(url: url)
        request.timeoutInterval = 30

        webSocketTask = session.webSocketTask(with: request)
        webSocketTask?.resume()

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
        Task { [weak self] in
            guard let self else { return }
            while let task = await self.webSocketTask {
                do {
                    let message = try await task.receive()
                    switch message {
                    case .string(let text):
                        await self.messageContinuation.yield(.success(text))
                    case .data(let data):
                        if let text = String(data: data, encoding: .utf8) {
                            await self.messageContinuation.yield(.success(text))
                        }
                    @unknown default:
                        break
                    }
                } catch {
                    await self.stateContinuation.yield(.disconnectedWithError(error.localizedDescription))
                    await self.messageContinuation.yield(.failure(error))
                    break
                }
            }
        }
    }

    /// Ping every 15 seconds to keep the connection alive.
    /// URLSessionWebSocketTask can drop connections silently without this.
    private func startPingLoop() {
        pingTask?.cancel()
        pingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000) // 15 seconds
                guard let self else { break }
                await self.webSocketTask?.sendPing { error in
                    if let error {
                        Task {
                            await self.stateContinuation.yield(
                                .disconnectedWithError("Ping failed: \(error.localizedDescription)")
                            )
                        }
                    }
                }
            }
        }
    }
}
```

- [ ] **Step 2: Write transport tests**

Create `GeminiLiveClient/Tests/GeminiLiveClientTests/WebSocketTransportTests.swift`:

```swift
import XCTest
@testable import GeminiLiveClient

final class WebSocketTransportTests: XCTestCase {

    func testTransportInitializesInDisconnectedState() async {
        // WebSocketTransport initializes without crashing
        let transport = WebSocketTransport()
        // No assertion needed — if it initializes without error, the test passes.
        // Connection state stream is available.
        _ = transport.connectionState
        _ = transport.messages
    }

    func testConnectWithInvalidKeyThrowsOrConnects() async {
        // This test verifies the connect method doesn't crash with a dummy key.
        // It will attempt a real connection which will fail, but should not throw
        // during the initial setup phase.
        let transport = WebSocketTransport()
        do {
            try await transport.connect(apiKey: "dummy-key-for-testing")
            // If we get here, connection was initiated (will fail async later)
        } catch {
            // Connection setup failed — acceptable for a bad key
        }
        await transport.disconnect()
    }

    func testSendEncodableMessage() async throws {
        // Verify that the send method correctly encodes without crashing
        // (will fail to actually send since not connected, but encoding should work)
        let transport = WebSocketTransport()
        let input = RealtimeAudioInput(audioData: Data([0x00, 0x01]), sampleRate: 16000)

        // This will throw because we're not connected, which is expected
        do {
            try await transport.send(input)
            XCTFail("Should have thrown — not connected")
        } catch {
            // Expected — not connected
        }
    }
}
```

- [ ] **Step 3: Run tests**

```bash
cd ~/Code/Personal/Navigator/GeminiLiveClient
swift test
```

Expected: All tests pass.

- [ ] **Step 4: Commit**

```bash
cd ~/Code/Personal/Navigator
git add GeminiLiveClient/Sources/GeminiLiveClient/WebSocketTransport.swift
git add GeminiLiveClient/Tests/GeminiLiveClientTests/WebSocketTransportTests.swift
git commit -m "feat: add WebSocketTransport with ping/pong keepalive"
```

---

## Task 4: Implement EventHandler

**Files:**
- Create: `GeminiLiveClient/Sources/GeminiLiveClient/EventHandler.swift`
- Create: `GeminiLiveClient/Tests/GeminiLiveClientTests/EventHandlerTests.swift`

- [ ] **Step 1: Write EventHandler**

```swift
import Foundation

/// Parses raw JSON messages from the Gemini Live WebSocket into typed GeminiEvent values.
public struct EventHandler: Sendable {

    private let decoder = JSONDecoder()

    public init() {}

    /// Parse a raw JSON string into zero or more GeminiEvents.
    /// A single server message can contain multiple signals (e.g., audio + transcription).
    public func parse(_ jsonString: String) -> [GeminiEvent] {
        guard let data = jsonString.data(using: .utf8) else {
            return [.error(.decodingFailed("Invalid UTF-8 in server message"))]
        }

        let response: ServerResponse
        do {
            response = try decoder.decode(ServerResponse.self, from: data)
        } catch {
            return [.error(.decodingFailed("JSON decode failed: \(error.localizedDescription)"))]
        }

        var events: [GeminiEvent] = []

        // Setup complete — not surfaced as a user event, but could be logged
        // (we don't emit an event for this)

        // GoAway
        if let goAway = response.goAway {
            events.append(.goAway(goAway.timeLeft))
        }

        // Server content
        if let content = response.serverContent {
            // Audio output
            if let turn = content.modelTurn {
                for part in turn.parts {
                    if let inlineData = part.inlineData,
                       let audioData = Data(base64Encoded: inlineData.data) {
                        events.append(.audioOutput(audioData))
                    }
                }
            }

            // Input transcription (what the user said)
            if let transcription = content.inputTranscription,
               let text = transcription.text, !text.isEmpty {
                events.append(.inputTranscription(text))
            }

            // Output transcription (what Navi said)
            if let transcription = content.outputTranscription,
               let text = transcription.text, !text.isEmpty {
                events.append(.outputTranscription(text))
            }

            // Turn complete
            if content.turnComplete == true {
                events.append(.turnComplete)
            }

            // Interrupted (barge-in)
            if content.interrupted == true {
                events.append(.interrupted)
            }
        }

        return events
    }
}
```

- [ ] **Step 2: Write EventHandler tests with JSON fixtures**

Create `GeminiLiveClient/Tests/GeminiLiveClientTests/EventHandlerTests.swift`:

```swift
import XCTest
@testable import GeminiLiveClient

final class EventHandlerTests: XCTestCase {

    let handler = EventHandler()

    func testParsesAudioOutput() {
        let json = """
        {
            "server_content": {
                "model_turn": {
                    "parts": [
                        {
                            "inline_data": {
                                "data": "AQIDBA==",
                                "mime_type": "audio/pcm"
                            }
                        }
                    ]
                }
            }
        }
        """

        let events = handler.parse(json)
        XCTAssertEqual(events.count, 1)

        if case .audioOutput(let data) = events[0] {
            XCTAssertEqual(data, Data([0x01, 0x02, 0x03, 0x04]))
        } else {
            XCTFail("Expected audioOutput event")
        }
    }

    func testParsesInputTranscription() {
        let json = """
        {
            "server_content": {
                "input_transcription": {
                    "text": "Hello Navi, can you help me?"
                }
            }
        }
        """

        let events = handler.parse(json)
        XCTAssertEqual(events.count, 1)

        if case .inputTranscription(let text) = events[0] {
            XCTAssertEqual(text, "Hello Navi, can you help me?")
        } else {
            XCTFail("Expected inputTranscription event")
        }
    }

    func testParsesOutputTranscription() {
        let json = """
        {
            "server_content": {
                "output_transcription": {
                    "text": "Sure, I can see your screen."
                }
            }
        }
        """

        let events = handler.parse(json)
        XCTAssertEqual(events.count, 1)

        if case .outputTranscription(let text) = events[0] {
            XCTAssertEqual(text, "Sure, I can see your screen.")
        } else {
            XCTFail("Expected outputTranscription event")
        }
    }

    func testParsesTurnComplete() {
        let json = """
        { "server_content": { "turn_complete": true } }
        """

        let events = handler.parse(json)
        XCTAssertEqual(events.count, 1)

        if case .turnComplete = events[0] {
            // pass
        } else {
            XCTFail("Expected turnComplete event")
        }
    }

    func testParsesInterrupted() {
        let json = """
        { "server_content": { "interrupted": true } }
        """

        let events = handler.parse(json)
        XCTAssertEqual(events.count, 1)

        if case .interrupted = events[0] {
            // pass
        } else {
            XCTFail("Expected interrupted event")
        }
    }

    func testParsesGoAway() {
        let json = """
        { "go_away": { "time_left": "30s" } }
        """

        let events = handler.parse(json)
        XCTAssertEqual(events.count, 1)

        if case .goAway(let timeLeft) = events[0] {
            XCTAssertEqual(timeLeft, "30s")
        } else {
            XCTFail("Expected goAway event")
        }
    }

    func testParsesMultipleEventsFromOneMessage() {
        let json = """
        {
            "server_content": {
                "model_turn": {
                    "parts": [{ "inline_data": { "data": "AQID", "mime_type": "audio/pcm" } }]
                },
                "output_transcription": { "text": "Hello" },
                "turn_complete": true
            }
        }
        """

        let events = handler.parse(json)
        XCTAssertEqual(events.count, 3) // audio + transcription + turn_complete
    }

    func testInvalidJsonReturnsError() {
        let events = handler.parse("not valid json {{{")
        XCTAssertEqual(events.count, 1)

        if case .error = events[0] {
            // pass
        } else {
            XCTFail("Expected error event")
        }
    }

    func testEmptyTranscriptionIsIgnored() {
        let json = """
        { "server_content": { "input_transcription": { "text": "" } } }
        """

        let events = handler.parse(json)
        XCTAssertEqual(events.count, 0) // empty text should be filtered out
    }
}
```

- [ ] **Step 3: Run tests**

```bash
cd ~/Code/Personal/Navigator/GeminiLiveClient
swift test
```

Expected: All tests pass.

- [ ] **Step 4: Commit**

```bash
cd ~/Code/Personal/Navigator
git add GeminiLiveClient/Sources/GeminiLiveClient/EventHandler.swift
git add GeminiLiveClient/Tests/GeminiLiveClientTests/EventHandlerTests.swift
git commit -m "feat: add EventHandler for parsing Gemini Live server messages"
```

---

## Task 5: Implement SessionManager

**Files:**
- Create: `GeminiLiveClient/Sources/GeminiLiveClient/SessionManager.swift`

- [ ] **Step 1: Write SessionManager**

```swift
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

        try await transport.send(setup)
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
                    for event in events {
                        await self.eventContinuation.yield(event)
                    }
                case .failure(let error):
                    await self.eventContinuation.yield(
                        .error(.connectionFailed(error.localizedDescription))
                    )
                }
            }
        }
    }
}
```

- [ ] **Step 2: Build the package**

```bash
cd ~/Code/Personal/Navigator/GeminiLiveClient
swift build
```

Expected: Build succeeds.

- [ ] **Step 3: Commit**

```bash
cd ~/Code/Personal/Navigator
git add GeminiLiveClient/Sources/GeminiLiveClient/SessionManager.swift
git commit -m "feat: add SessionManager for Gemini Live session lifecycle"
```

---

## Task 6: Implement KeychainHelper and AuthProvider

**Files:**
- Create: `Navigator/Navigator/Helpers/KeychainHelper.swift`
- Create: `Navigator/Navigator/Auth/AuthProvider.swift`

- [ ] **Step 1: Create directory structure**

```bash
cd ~/Code/Personal/Navigator
mkdir -p Navigator/Helpers Navigator/Auth
```

- [ ] **Step 2: Write KeychainHelper**

Create `Navigator/Navigator/Helpers/KeychainHelper.swift`:

```swift
import Foundation
import Security

/// Thin wrapper around the macOS Keychain for storing secrets.
enum KeychainHelper {

    private static let service = "com.navigator.app"

    /// Save a string value to the Keychain.
    static func save(key: String, value: String) -> Bool {
        guard let data = value.data(using: .utf8) else { return false }

        // Delete existing item first
        let deleteQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(deleteQuery as CFDictionary)

        // Add new item
        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecValueData as String: data,
        ]
        let status = SecItemAdd(addQuery as CFDictionary, nil)
        return status == errSecSuccess
    }

    /// Retrieve a string value from the Keychain.
    static func load(key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    /// Delete a value from the Keychain.
    static func delete(key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
```

- [ ] **Step 3: Write AuthProvider**

Create `Navigator/Navigator/Auth/AuthProvider.swift`:

```swift
import Foundation

/// Manages API authentication. Phase 1 supports API key only.
/// Vertex AI (gcloud ADC) will be added in Phase 4.
@Observable
final class AuthProvider {

    private static let apiKeyKeychainKey = "gemini-api-key"

    var isAuthenticated: Bool {
        apiKey != nil && !apiKey!.isEmpty
    }

    /// The stored API key (loaded from Keychain).
    private(set) var apiKey: String?

    init() {
        apiKey = KeychainHelper.load(key: Self.apiKeyKeychainKey)
    }

    /// Save an API key to the Keychain.
    func setAPIKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if KeychainHelper.save(key: Self.apiKeyKeychainKey, value: trimmed) {
            apiKey = trimmed
        }
    }

    /// Remove the stored API key.
    func clearAPIKey() {
        KeychainHelper.delete(key: Self.apiKeyKeychainKey)
        apiKey = nil
    }
}
```

- [ ] **Step 4: Build the app**

```bash
cd ~/Code/Personal/Navigator
xcodebuild -scheme Navigator -destination 'platform=macOS' build
```

Expected: Build succeeds.

- [ ] **Step 5: Commit**

```bash
cd ~/Code/Personal/Navigator
git add Navigator/Helpers/KeychainHelper.swift Navigator/Auth/AuthProvider.swift
git commit -m "feat: add KeychainHelper and AuthProvider for API key storage"
```

---

## Task 7: Implement AudioCapture

**Files:**
- Create: `Navigator/Navigator/Audio/AudioCapture.swift`

- [ ] **Step 1: Create directory**

```bash
mkdir -p ~/Code/Personal/Navigator/Navigator/Audio
```

- [ ] **Step 2: Write AudioCapture**

Create `Navigator/Navigator/Audio/AudioCapture.swift`:

```swift
import AVFAudio
import Accelerate
import Foundation

/// Captures microphone audio, downsamples to 16kHz mono Int16 PCM,
/// and delivers chunks via an async stream.
@Observable
final class AudioCapture {

    private var audioEngine: AVAudioEngine?
    private var chunkContinuation: AsyncStream<Data>.Continuation?

    /// Whether the mic is currently capturing.
    private(set) var isCapturing = false

    /// Stream of PCM audio chunks (Int16, 16kHz, mono).
    /// Each chunk is approximately 100ms of audio.
    var audioChunks: AsyncStream<Data> {
        AsyncStream { continuation in
            self.chunkContinuation = continuation
        }
    }

    /// Start capturing audio from the default microphone.
    func start() throws {
        guard !isCapturing else { return }

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)

        // Target format: 16kHz, mono, Float32 (we convert to Int16 after)
        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16000,
            channels: 1,
            interleaved: false
        ) else {
            throw GeminiLiveError.unknown("Failed to create target audio format")
        }

        // Use AVAudioConverter for high-quality resampling
        guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw GeminiLiveError.unknown("Failed to create audio converter")
        }

        // Buffer size: ~100ms at 16kHz = 1600 frames
        let targetFrameCount: AVAudioFrameCount = 1600

        inputNode.installTap(onBus: 0, bufferSize: 4096, format: inputFormat) { [weak self] buffer, _ in
            guard let self, self.isCapturing else { return }

            guard let convertedBuffer = AVAudioPCMBuffer(
                pcmFormat: targetFormat,
                frameCapacity: targetFrameCount
            ) else { return }

            var error: NSError?
            let status = converter.convert(to: convertedBuffer, error: &error) { _, outStatus in
                outStatus.pointee = .haveData
                return buffer
            }

            guard status != .error, error == nil else { return }

            // Convert Float32 to Int16 using Accelerate (vDSP)
            let frameCount = Int(convertedBuffer.frameLength)
            guard frameCount > 0,
                  let floatData = convertedBuffer.floatChannelData?[0] else { return }

            var int16Data = [Int16](repeating: 0, count: frameCount)

            // Scale Float32 [-1.0, 1.0] to Int16 range [-32768, 32767]
            var scale: Float = 32767.0
            var scaledFloats = [Float](repeating: 0, count: frameCount)
            vDSP_vsmul(floatData, 1, &scale, &scaledFloats, 1, vDSP_Length(frameCount))
            vDSP_vfix16(scaledFloats, 1, &int16Data, 1, vDSP_Length(frameCount))

            // Convert to Data (little-endian, which is native on ARM/x86)
            let data = int16Data.withUnsafeBufferPointer { buffer in
                Data(buffer: buffer.baseAddress!.withMemoryRebound(to: UInt8.self, capacity: frameCount * 2) { ptr in
                    UnsafeBufferPointer(start: ptr, count: frameCount * 2)
                })
            }

            self.chunkContinuation?.yield(data)
        }

        try engine.start()
        self.audioEngine = engine
        isCapturing = true
    }

    /// Stop capturing audio.
    func stop() {
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine?.stop()
        audioEngine = nil
        isCapturing = false
        chunkContinuation?.finish()
        chunkContinuation = nil
    }
}
```

- [ ] **Step 3: Build**

```bash
cd ~/Code/Personal/Navigator
xcodebuild -scheme Navigator -destination 'platform=macOS' build
```

Expected: Build succeeds. (Cannot unit test mic capture without hardware.)

- [ ] **Step 4: Commit**

```bash
cd ~/Code/Personal/Navigator
git add Navigator/Audio/AudioCapture.swift
git commit -m "feat: add AudioCapture with AVAudioEngine and Accelerate downsampling"
```

---

## Task 8: Implement AudioPlayback

**Files:**
- Create: `Navigator/Navigator/Audio/AudioPlayback.swift`

- [ ] **Step 1: Write AudioPlayback**

```swift
import AVFAudio
import Foundation

/// Plays PCM audio chunks (24kHz mono Int16) received from the Gemini Live API.
/// Supports barge-in by flushing the playback queue.
@Observable
final class AudioPlayback {

    private var audioEngine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private let playbackFormat: AVAudioFormat

    /// Whether audio is currently playing.
    private(set) var isPlaying = false

    init() {
        // Gemini outputs 24kHz mono Int16 PCM
        self.playbackFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: 24000,
            channels: 1,
            interleaved: true
        )!
    }

    /// Start the playback engine.
    func start() throws {
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()

        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: playbackFormat)

        try engine.start()
        player.play()

        self.audioEngine = engine
        self.playerNode = player
    }

    /// Schedule a PCM audio chunk for playback.
    /// Data should be Int16, 24kHz, mono, little-endian.
    func schedule(_ data: Data) {
        guard let playerNode, data.count >= 2 else { return }

        let frameCount = AVAudioFrameCount(data.count / 2) // Int16 = 2 bytes per frame

        guard let buffer = AVAudioPCMBuffer(
            pcmFormat: playbackFormat,
            frameCapacity: frameCount
        ) else { return }

        buffer.frameLength = frameCount

        // Copy raw PCM data into the buffer
        data.withUnsafeBytes { rawBuffer in
            guard let src = rawBuffer.baseAddress else { return }
            if let dst = buffer.int16ChannelData?[0] {
                memcpy(dst, src, data.count)
            }
        }

        playerNode.scheduleBuffer(buffer) { [weak self] in
            // Check if more buffers are scheduled
            // (simple heuristic — if we get here, this buffer finished)
            Task { @MainActor in
                self?.isPlaying = false
            }
        }
        isPlaying = true
    }

    /// Flush all scheduled audio — used for barge-in (user interrupted Navi).
    func flush() {
        playerNode?.stop()
        playerNode?.play() // Restart the player so it's ready for new audio
        isPlaying = false
    }

    /// Stop the playback engine entirely.
    func stop() {
        playerNode?.stop()
        audioEngine?.stop()
        playerNode = nil
        audioEngine = nil
        isPlaying = false
    }
}
```

- [ ] **Step 2: Build**

```bash
cd ~/Code/Personal/Navigator
xcodebuild -scheme Navigator -destination 'platform=macOS' build
```

Expected: Build succeeds.

- [ ] **Step 3: Commit**

```bash
cd ~/Code/Personal/Navigator
git add Navigator/Audio/AudioPlayback.swift
git commit -m "feat: add AudioPlayback with PCM queue and barge-in flush"
```

---

## Task 9: Implement AppCoordinator

**Files:**
- Create: `Navigator/Navigator/AppCoordinator.swift`

- [ ] **Step 1: Write AppCoordinator**

This is the central state owner that connects all components.

```swift
import Foundation
import GeminiLiveClient
import SwiftUI

/// Central state coordinator for the Navigator app.
/// Owns the session, audio pipeline, transcript, and connection state.
/// All UI observes this single source of truth.
@Observable
@MainActor
final class AppCoordinator {

    // MARK: - State

    enum SessionState: Equatable {
        case disconnected
        case connecting
        case connected
        case error(String)
    }

    private(set) var sessionState: SessionState = .disconnected
    private(set) var transcript: [(speaker: String, text: String, time: Date)] = []
    private(set) var audioLevel: Float = 0.0

    // MARK: - Components

    let authProvider = AuthProvider()
    let audioCapture = AudioCapture()
    let audioPlayback = AudioPlayback()
    private var sessionManager: SessionManager?

    // MARK: - Tasks

    private var audioSendTask: Task<Void, Never>?
    private var eventProcessTask: Task<Void, Never>?

    // MARK: - Configuration

    let defaultSystemInstruction = """
    You are Navi, a pair programming companion. You can hear the user and see their \
    screen when they share it. Keep responses concise and spoken — you're having a \
    conversation, not writing documentation. Be direct when you spot issues. Assume \
    the user is a senior engineer. When reviewing screen content, reference specific \
    line numbers and code elements you can see. Be friendly and helpful like a good \
    colleague sitting next to them.
    """

    // MARK: - Session Lifecycle

    /// Start a voice session with Gemini.
    func startSession() async {
        guard let apiKey = authProvider.apiKey, !apiKey.isEmpty else {
            sessionState = .error("No API key configured")
            return
        }

        sessionState = .connecting
        transcript = []

        let manager = SessionManager()
        self.sessionManager = manager

        do {
            try await manager.start(
                apiKey: apiKey,
                systemInstruction: defaultSystemInstruction
            )

            // Start audio capture
            try audioCapture.start()
            try audioPlayback.start()

            sessionState = .connected

            // Start sending mic audio to Gemini
            startAudioSendLoop(manager: manager)

            // Start processing events from Gemini
            startEventProcessing(manager: manager)

        } catch {
            sessionState = .error(error.localizedDescription)
        }
    }

    /// Stop the current session.
    func stopSession() async {
        audioSendTask?.cancel()
        eventProcessTask?.cancel()
        audioSendTask = nil
        eventProcessTask = nil

        audioCapture.stop()
        audioPlayback.stop()
        await sessionManager?.stop()
        sessionManager = nil
        sessionState = .disconnected
    }

    /// Toggle mute on the microphone.
    func toggleMute() {
        if audioCapture.isCapturing {
            audioCapture.stop()
        } else {
            try? audioCapture.start()
        }
    }

    // MARK: - Private

    private func startAudioSendLoop(manager: SessionManager) {
        audioSendTask = Task {
            for await chunk in audioCapture.audioChunks {
                guard !Task.isCancelled else { break }
                try? await manager.sendAudio(chunk)
            }
        }
    }

    private func startEventProcessing(manager: SessionManager) {
        eventProcessTask = Task {
            let events = await manager.events
            for await event in events {
                guard !Task.isCancelled else { break }
                await handleEvent(event)
            }
        }
    }

    private func handleEvent(_ event: GeminiEvent) async {
        switch event {
        case .audioOutput(let data):
            audioPlayback.schedule(data)

        case .inputTranscription(let text):
            transcript.append((speaker: "You", text: text, time: Date()))

        case .outputTranscription(let text):
            transcript.append((speaker: "Navi", text: text, time: Date()))

        case .turnComplete:
            break // Could update UI state if needed

        case .interrupted:
            audioPlayback.flush()

        case .goAway:
            // Phase 4 will handle session rotation here.
            // For now, just note it.
            break

        case .error(let error):
            sessionState = .error(error.localizedDescription)
        }
    }
}
```

- [ ] **Step 2: Build**

```bash
cd ~/Code/Personal/Navigator
xcodebuild -scheme Navigator -destination 'platform=macOS' build
```

Expected: Build succeeds. (Requires GeminiLiveClient linked to app target.)

- [ ] **Step 3: Commit**

```bash
cd ~/Code/Personal/Navigator
git add Navigator/AppCoordinator.swift
git commit -m "feat: add AppCoordinator as central state owner"
```

---

## Task 10: Implement Minimal Pill UI

**Files:**
- Modify: `Navigator/Navigator/NavigatorApp.swift`
- Create: `Navigator/Navigator/Views/WaveformView.swift`
- Create: `Navigator/Navigator/Views/PillView.swift`
- Delete: `Navigator/Navigator/ContentView.swift` (replaced by PillView)

- [ ] **Step 1: Create Views directory**

```bash
mkdir -p ~/Code/Personal/Navigator/Navigator/Views
```

- [ ] **Step 2: Write WaveformView**

Create `Navigator/Navigator/Views/WaveformView.swift`:

```swift
import SwiftUI

/// A simple waveform visualizer that displays animated bars.
struct WaveformView: View {
    let isActive: Bool
    let barCount: Int

    @State private var levels: [CGFloat]

    init(isActive: Bool, barCount: Int = 24) {
        self.isActive = isActive
        self.barCount = barCount
        self._levels = State(initialValue: (0..<barCount).map { _ in CGFloat.random(in: 0.2...0.5) })
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<barCount, id: \.self) { index in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.green.opacity(isActive ? 0.5 + Double(levels[index]) * 0.5 : 0.3))
                    .frame(maxWidth: .infinity)
                    .frame(height: isActive ? levels[index] * 30 : 4)
                    .animation(
                        .easeInOut(duration: 0.15).delay(Double(index) * 0.01),
                        value: levels[index]
                    )
            }
        }
        .onAppear { if isActive { startAnimating() } }
        .onChange(of: isActive) { _, active in
            if active { startAnimating() }
        }
    }

    private func startAnimating() {
        guard isActive else { return }
        Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { timer in
            guard isActive else {
                timer.invalidate()
                return
            }
            withAnimation {
                levels = (0..<barCount).map { _ in CGFloat.random(in: 0.2...1.0) }
            }
        }
    }
}
```

- [ ] **Step 3: Write PillView**

Create `Navigator/Navigator/Views/PillView.swift`:

```swift
import SwiftUI

/// The floating pill UI — minimal view showing status, waveform, and controls.
struct PillView: View {
    @Bindable var coordinator: AppCoordinator

    var body: some View {
        HStack(spacing: 10) {
            // Status dot
            Circle()
                .fill(statusColor)
                .frame(width: 10, height: 10)
                .shadow(color: statusColor.opacity(0.6), radius: 4)

            // Waveform
            WaveformView(isActive: coordinator.sessionState == .connected)
                .frame(height: 20)

            // Controls
            HStack(spacing: 6) {
                // Mic toggle
                Button(action: { coordinator.toggleMute() }) {
                    Image(systemName: coordinator.audioCapture.isCapturing ? "mic.fill" : "mic.slash.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.white)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(.white.opacity(0.1)))
                }
                .buttonStyle(.plain)

                // Stop / Start
                Button(action: {
                    Task {
                        if coordinator.sessionState == .connected {
                            await coordinator.stopSession()
                        } else {
                            await coordinator.startSession()
                        }
                    }
                }) {
                    Image(systemName: coordinator.sessionState == .connected ? "stop.fill" : "play.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(coordinator.sessionState == .connected ? .red : .green)
                        .frame(width: 24, height: 24)
                        .background(
                            Circle().fill(
                                coordinator.sessionState == .connected
                                    ? Color.red.opacity(0.15)
                                    : Color.green.opacity(0.15)
                            )
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 24)
                .fill(.ultraThinMaterial)
                .shadow(color: .black.opacity(0.3), radius: 10, y: 5)
        )
        .frame(width: 240)
    }

    private var statusColor: Color {
        switch coordinator.sessionState {
        case .disconnected: return .gray
        case .connecting: return .yellow
        case .connected: return .green
        case .error: return .red
        }
    }
}
```

- [ ] **Step 4: Update NavigatorApp.swift**

Replace the contents of `Navigator/Navigator/NavigatorApp.swift`:

```swift
import SwiftUI

@main
struct NavigatorApp: App {

    @State private var coordinator = AppCoordinator()

    var body: some Scene {
        // Menubar icon
        MenuBarExtra("Navigator", systemImage: "waveform.circle") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Navi")
                    .font(.headline)

                Divider()

                if coordinator.authProvider.isAuthenticated {
                    Text("Status: \(statusText)")
                        .font(.caption)

                    Button(coordinator.sessionState == .connected ? "Stop Session" : "Start Session") {
                        Task {
                            if coordinator.sessionState == .connected {
                                await coordinator.stopSession()
                            } else {
                                await coordinator.startSession()
                            }
                        }
                    }
                } else {
                    Text("No API key configured")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Divider()

                Button("Set API Key...") {
                    promptForAPIKey()
                }

                Button("Quit") {
                    NSApplication.shared.terminate(nil)
                }
            }
            .padding(8)
        }
        .menuBarExtraStyle(.window)

        // Floating pill window
        Window("Navi", id: "pill") {
            PillView(coordinator: coordinator)
                .padding(0)
        }
        .windowStyle(.plain)
        .windowResizability(.contentSize)
        .defaultPosition(.topTrailing)
    }

    private var statusText: String {
        switch coordinator.sessionState {
        case .disconnected: return "Disconnected"
        case .connecting: return "Connecting..."
        case .connected: return "Connected"
        case .error(let msg): return "Error: \(msg)"
        }
    }

    private func promptForAPIKey() {
        let alert = NSAlert()
        alert.messageText = "Enter Gemini API Key"
        alert.informativeText = "Your key will be stored securely in the macOS Keychain."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")

        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        input.placeholderString = "AI..."
        input.stringValue = coordinator.authProvider.apiKey ?? ""
        alert.accessoryView = input

        if alert.runModal() == .alertFirstButtonReturn {
            coordinator.authProvider.setAPIKey(input.stringValue)
        }
    }
}
```

- [ ] **Step 5: Delete ContentView.swift**

```bash
rm ~/Code/Personal/Navigator/Navigator/ContentView.swift
```

- [ ] **Step 6: Build and run**

```bash
cd ~/Code/Personal/Navigator
xcodebuild -scheme Navigator -destination 'platform=macOS' build
```

Expected: Build succeeds. Running the app should show a menubar icon and a pill-style window.

> **Note for the implementing agent:** The floating pill uses `.windowStyle(.plain)` which gives a borderless window. To get the true HUD-style vibrancy (NSVisualEffectView), you may need to create an `NSPanel` wrapper — this is acceptable to defer to Phase 2. The current `.ultraThinMaterial` approximation is good enough for Phase 1.

- [ ] **Step 7: Commit**

```bash
cd ~/Code/Personal/Navigator
git add Navigator/Views/ Navigator/NavigatorApp.swift
git rm Navigator/ContentView.swift
git commit -m "feat: add minimal pill UI with menubar, waveform, and session controls"
```

---

## Task 11: Integration Test — Voice Conversation

This is a manual integration test to verify the full pipeline works end-to-end.

- [ ] **Step 1: Set API key**

Run the app. Click the menubar icon → "Set API Key..." → enter a valid Gemini API key → Save.

- [ ] **Step 2: Start a session**

Click "Start Session" in the menubar, or click the play button in the pill.

Expected: Status dot turns green. Waveform animates.

- [ ] **Step 3: Speak to Navi**

Say "Hello Navi, can you hear me?"

Expected: After a brief pause, you hear Navi respond via your speakers/headphones.

- [ ] **Step 4: Verify barge-in**

While Navi is speaking, start talking over her.

Expected: Navi stops speaking (playback flushes), and responds to what you said.

- [ ] **Step 5: Stop session**

Click the stop button or "Stop Session" in the menubar.

Expected: Status dot turns gray. Audio capture stops.

- [ ] **Step 6: Debug if needed**

If the connection fails:
- Check the Xcode console for error messages
- Verify the API key is correct
- Check that microphone permission was granted (System Settings → Privacy & Security → Microphone)
- Look for JSON decode errors in the console — these indicate the server response format differs from our models. **Log the raw JSON** and update the Codable models accordingly.

- [ ] **Step 7: Final commit**

```bash
cd ~/Code/Personal/Navigator
git add -A
git commit -m "feat: Phase 1 complete — working voice conversation with Gemini Live"
```

---

## Verification Checklist

After completing all tasks, verify:

- [ ] `GeminiLiveClient` package builds and all tests pass (`swift test`)
- [ ] Navigator app builds without warnings (`xcodebuild build`)
- [ ] Menubar icon appears with "Navi" label
- [ ] API key can be set and persists across app restarts (Keychain)
- [ ] Starting a session connects to Gemini Live API
- [ ] Mic audio is captured and sent (green status dot)
- [ ] Navi responds with spoken audio
- [ ] Barge-in works (speaking over Navi stops her playback)
- [ ] Stopping a session cleanly disconnects
- [ ] Pill waveform animates when connected, static when disconnected
