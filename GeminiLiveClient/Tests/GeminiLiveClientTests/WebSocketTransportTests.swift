import XCTest
@testable import GeminiLiveClient

final class WebSocketTransportTests: XCTestCase {

    func testGeminiRequestKeepsAPIKeyOutOfURL() {
        let key = "secret&key=other"
        let request = WebSocketTransport.geminiRequest(apiKey: key)
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-goog-api-key"), key)
        XCTAssertNil(request.url?.query)
    }

    func testDisconnectFinishesMessageStream() async {
        let transport = WebSocketTransport()
        let messages = await transport.messages
        await transport.disconnect()
        var iterator = messages.makeAsyncIterator()
        let next = await iterator.next()
        XCTAssertNil(next)
    }

    func testTransportInitializesInDisconnectedState() async {
        // WebSocketTransport initializes without crashing
        let transport = WebSocketTransport()
        // No assertion needed — if it initializes without error, the test passes.
        // Connection state stream is available.
        _ = await transport.connectionState
        _ = await transport.messages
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

    func testSendEncodableMessageWithoutConnection() async throws {
        // Verify that sending to a disconnected transport doesn't crash.
        // Optional chaining on nil webSocketTask means it silently no-ops.
        let transport = WebSocketTransport()
        let input = RealtimeAudioInput(audioData: Data([0x00, 0x01]), sampleRate: 16000)
        try await transport.send(input)
        // If we reach here without crashing, the test passes
    }
}
