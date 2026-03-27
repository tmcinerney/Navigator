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
