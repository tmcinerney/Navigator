import SwiftUI

/// Scrolling conversation transcript showing timestamped messages.
struct TranscriptView: View {
    let transcript: [TranscriptEntry]
    var assistantName: String = "Navi"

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
                                    .foregroundStyle(entry.speaker == assistantName ? .blue.opacity(0.6) : .secondary)

                                Text(Self.timeFormatter.string(from: entry.time))
                                    .font(.system(size: 9))
                                    .foregroundStyle(.tertiary)
                            }

                            Text(entry.text)
                                .font(.system(size: 12))
                                .foregroundStyle(entry.speaker == assistantName ? .blue.opacity(0.85) : .primary.opacity(0.8))
                                .lineSpacing(2)
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .id(entry.id)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: transcript.count) { _, _ in
                // Auto-scroll to latest message
                if let last = transcript.last {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
        }
    }
}
