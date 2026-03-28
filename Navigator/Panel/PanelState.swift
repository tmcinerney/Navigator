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
    let id = UUID()
    let speaker: String
    var text: String
    let time = Date()
}
