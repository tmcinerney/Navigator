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
