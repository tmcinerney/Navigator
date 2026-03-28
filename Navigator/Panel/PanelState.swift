import Foundation

/// The three visual states of the floating panel.
enum PanelState: Equatable {
    case pill
    case expanded
    case expandedWithTranscript
}

/// A single line in the conversation transcript.
/// Consecutive fragments from the same speaker are appended to the same entry.
struct TranscriptEntry: Identifiable {
    enum EntryType {
        case message
        case system
        case error
    }

    let id = UUID()
    let speaker: String
    var text: String
    let time = Date()
    let type: EntryType

    init(speaker: String, text: String, type: EntryType = .message) {
        self.speaker = speaker
        self.text = text
        self.type = type
    }
}
