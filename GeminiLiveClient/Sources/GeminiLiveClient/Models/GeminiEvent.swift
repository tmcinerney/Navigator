import Foundation

/// Typed events emitted by the Gemini Live session.
public enum GeminiEvent: Sendable {
    case audioOutput(Data)
    case inputTranscription(String)
    case outputTranscription(String)
    case turnComplete
    case interrupted
    case setupComplete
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
