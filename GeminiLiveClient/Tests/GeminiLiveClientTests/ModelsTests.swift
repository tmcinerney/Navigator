import XCTest
@testable import GeminiLiveClient

final class ModelsTests: XCTestCase {

    // MARK: - Setup Message Encoding

    func testSetupMessageEncodesCorrectly() throws {
        let setup = SetupMessage(
            setup: SetupConfig(
                model: "models/gemini-4-live",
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
        XCTAssertEqual(setupDict["model"] as? String, "models/gemini-4-live")

        let genConfig = setupDict["generationConfig"] as! [String: Any]
        XCTAssertEqual(genConfig["responseModalities"] as? [String], ["AUDIO"])
    }

    // MARK: - Audio Input Encoding

    func testRealtimeAudioInputEncodesCorrectly() throws {
        let pcmData = Data([0x00, 0x01, 0x02, 0x03])
        let input = RealtimeAudioInput(audioData: pcmData, sampleRate: 16000)

        let encoder = JSONEncoder()
        let data = try encoder.encode(input)
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]

        let realtimeInput = json["realtimeInput"] as! [String: Any]
        let audio = realtimeInput["audio"] as! [String: Any]
        XCTAssertEqual(audio["mimeType"] as? String, "audio/pcm;rate=16000")
        XCTAssertEqual(audio["data"] as? String, pcmData.base64EncodedString())
    }

    // MARK: - Server Response Decoding

    func testServerContentWithAudioDecodes() throws {
        let json = """
        {
            "serverContent": {
                "modelTurn": {
                    "parts": [
                        {
                            "inlineData": {
                                "data": "AQIDBA==",
                                "mimeType": "audio/pcm"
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
            "serverContent": {
                "inputTranscription": {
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
            "serverContent": {
                "turnComplete": true
            }
        }
        """.data(using: .utf8)!

        let response = try JSONDecoder().decode(ServerResponse.self, from: json)
        XCTAssertEqual(response.serverContent?.turnComplete, true)
    }

    func testServerContentInterruptedDecodes() throws {
        let json = """
        {
            "serverContent": {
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
            "goAway": {
                "timeLeft": "30s"
            }
        }
        """.data(using: .utf8)!

        let response = try JSONDecoder().decode(ServerResponse.self, from: json)
        XCTAssertNotNil(response.goAway)
        XCTAssertEqual(response.goAway?.timeLeft, "30s")
    }

    func testSessionResumptionUpdateDecodes() throws {
        let json = """
        {
            "sessionResumptionUpdate": {
                "newHandle": "handle-uuid-123",
                "resumable": true
            }
        }
        """.data(using: .utf8)!

        let response = try JSONDecoder().decode(ServerResponse.self, from: json)
        XCTAssertNotNil(response.sessionResumptionUpdate)
        XCTAssertEqual(response.sessionResumptionUpdate?.newHandle, "handle-uuid-123")
        XCTAssertEqual(response.sessionResumptionUpdate?.resumable, true)
    }

    func testContextWindowCompressionEncodes() throws {
        let config = ContextWindowCompressionConfig(
            triggerTokens: 100_000,
            slidingWindow: SlidingWindow(targetTokens: 50_000)
        )

        let data = try JSONEncoder().encode(config)
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        XCTAssertEqual(json["triggerTokens"] as? Int, 100_000)

        let window = json["slidingWindow"] as! [String: Any]
        XCTAssertEqual(window["targetTokens"] as? Int, 50_000)
    }
    func testInitialSessionResumptionEncodesAsEmptyObject() throws {
        let config = SetupConfig(
            model: "models/gemini-4-live",
            contextWindowCompression: ContextWindowCompressionConfig(
                triggerTokens: 100_000,
                slidingWindow: SlidingWindow(targetTokens: 50_000)
            ),
            sessionResumption: SessionResumptionConfig()
        )
        let data = try JSONEncoder().encode(SetupMessage(setup: config))
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let setup = json["setup"] as! [String: Any]
        XCTAssertEqual((setup["sessionResumption"] as? [String: Any])?.count, 0)
        XCTAssertNotNil(setup["contextWindowCompression"])
    }

    func testOnlyResumableNonemptyHandlesReplaceLastHandle() async {
        let manager = SessionManager()
        await manager.processResumptionUpdates([
            .sessionResumptionUpdate(handle: "valid", resumable: true),
            .sessionResumptionUpdate(handle: "invalid", resumable: false),
            .sessionResumptionUpdate(handle: nil, resumable: true),
            .sessionResumptionUpdate(handle: "", resumable: true),
            .sessionResumptionUpdate(handle: "unknown", resumable: nil)
        ])
        let handle = await manager.latestResumptionHandle
        XCTAssertEqual(handle, "valid")
        await manager.stop()
        let stoppedHandle = await manager.latestResumptionHandle
        XCTAssertNil(stoppedHandle)
    }


    func testSessionResumptionConfigEncodes() throws {
        let config = SessionResumptionConfig(handle: "my-handle-uuid")

        let data = try JSONEncoder().encode(config)
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        XCTAssertEqual(json["handle"] as? String, "my-handle-uuid")
    }

    func testSetupConfigWithCompressionAndResumption() throws {
        let setup = SetupMessage(
            setup: SetupConfig(
                model: "models/gemini-4-live",
                contextWindowCompression: ContextWindowCompressionConfig(
                    triggerTokens: 100_000,
                    slidingWindow: SlidingWindow(targetTokens: 50_000)
                ),
                sessionResumption: SessionResumptionConfig(handle: "resume-handle")
            )
        )

        let data = try JSONEncoder().encode(setup)
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let setupDict = json["setup"] as! [String: Any]

        XCTAssertNotNil(setupDict["contextWindowCompression"])
        XCTAssertNotNil(setupDict["sessionResumption"])

        let resumption = setupDict["sessionResumption"] as! [String: Any]
        XCTAssertEqual(resumption["handle"] as? String, "resume-handle")
    }

    func testSetupCompleteDecodes() throws {
        let json = """
        {
            "setupComplete": {}
        }
        """.data(using: .utf8)!

        let response = try JSONDecoder().decode(ServerResponse.self, from: json)
        XCTAssertNotNil(response.setupComplete)
    }
}
