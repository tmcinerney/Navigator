import SwiftUI

/// Scrolling conversation transcript showing timestamped messages.
struct TranscriptView: View {
    let transcript: [(speaker: String, text: String, time: Date)]

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "h:mm a"
        return f
    }()

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(transcript.enumerated()), id: \.offset) { index, entry in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(entry.speaker)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(entry.speaker == "Navi" ? .blue.opacity(0.6) : .white.opacity(0.4))

                                Text(Self.timeFormatter.string(from: entry.time))
                                    .font(.system(size: 9))
                                    .foregroundStyle(.white.opacity(0.2))
                            }

                            Text(entry.text)
                                .font(.system(size: 12))
                                .foregroundStyle(entry.speaker == "Navi" ? .blue.opacity(0.85) : .white.opacity(0.8))
                                .lineSpacing(2)
                                .textSelection(.enabled)
                        }
                        .id(index)
                    }
                }
            }
            .onChange(of: transcript.count) { _, _ in
                // Auto-scroll to latest message
                if let last = transcript.indices.last {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(last, anchor: .bottom)
                    }
                }
            }
        }
    }
}
