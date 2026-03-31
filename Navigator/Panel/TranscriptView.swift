import SwiftUI

/// Scrolling conversation transcript showing timestamped messages.
struct TranscriptView: View {
    let transcript: [TranscriptEntry]
    var assistantName: String = "Navi"

    private func speakerColor(for entry: TranscriptEntry) -> Color {
        switch entry.type {
        case .error: return .red.opacity(0.7)
        case .system: return .secondary.opacity(0.6)
        case .message: return entry.speaker == assistantName ? .blue.opacity(0.6) : .secondary
        }
    }

    private func textColor(for entry: TranscriptEntry) -> Color {
        switch entry.type {
        case .error: return .red.opacity(0.85)
        case .system: return .secondary.opacity(0.7)
        case .message: return entry.speaker == assistantName ? .blue.opacity(0.85) : .primary.opacity(0.8)
        }
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "h:mm a"
        return f
    }()

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10) {
                    if transcript.isEmpty {
                        Text("Waiting for conversation…")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    ForEach(transcript) { entry in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(entry.speaker)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(speakerColor(for: entry))

                                Text(Self.timeFormatter.string(from: entry.time))
                                    .font(.system(size: 9))
                                    .foregroundStyle(.tertiary)
                            }

                            Text(entry.text)
                                .font(.system(size: 12))
                                .foregroundStyle(textColor(for: entry))
                                .lineSpacing(2)
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .id(entry.id)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // AIDEV-NOTE: Two triggers needed — count for new entries,
            // last entry text for streaming updates to the same entry.
            .onChange(of: transcript.count) { _, _ in
                scrollToBottom(proxy: proxy)
            }
            .onChange(of: transcript.last?.text) { _, _ in
                scrollToBottom(proxy: proxy)
            }
        }
    }

    private func scrollToBottom(proxy: ScrollViewProxy) {
        if let last = transcript.last {
            withAnimation(.easeOut(duration: 0.2)) {
                proxy.scrollTo(last.id, anchor: .bottom)
            }
        }
    }
}
