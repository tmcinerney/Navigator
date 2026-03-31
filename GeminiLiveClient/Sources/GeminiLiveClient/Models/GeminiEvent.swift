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
    case sessionResumptionUpdate(handle: String?, resumable: Bool?)
    case error(GeminiLiveError)
}

public enum GeminiLiveError: LocalizedError, Sendable {
    case connectionFailed(String)
    case decodingFailed(String)
    case sessionExpired
    case unknown(String)

    public var errorDescription: String? {
        switch self {
        case .connectionFailed(let detail): return "Connection failed: \(detail)"
        case .decodingFailed(let detail): return "Decoding error: \(detail)"
        case .sessionExpired: return "Session expired"
        case .unknown(let detail): return detail
        }
    }
}

/// Connection state for the WebSocket transport.
public enum ConnectionState: Sendable, Equatable {
    case disconnected
    case connecting
    case connected
    case disconnectedWithError(String)
}
