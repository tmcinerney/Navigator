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

        // Setup complete
        if response.setupComplete != nil {
            events.append(.setupComplete)
        }

        // GoAway
        if let goAway = response.goAway {
            events.append(.goAway(goAway.timeLeft))
        }

        // Session resumption update (rolling handle for reconnection)
        if let resumption = response.sessionResumptionUpdate {
            events.append(.sessionResumptionUpdate(
                handle: resumption.newHandle,
                resumable: resumption.resumable
            ))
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

            // Turn complete (either turnComplete or generationComplete signals end of model output)
            if content.turnComplete == true || content.generationComplete == true {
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
