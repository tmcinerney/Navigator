import SwiftUI

/// A simple waveform visualizer that displays animated bars.
struct WaveformView: View {
    let isActive: Bool
    let barCount: Int

    @State private var levels: [CGFloat]

    init(isActive: Bool, barCount: Int = 24) {
        self.isActive = isActive
        self.barCount = barCount
        self._levels = State(initialValue: (0..<barCount).map { _ in CGFloat.random(in: 0.2...0.5) })
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<barCount, id: \.self) { index in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.green.opacity(isActive ? 0.5 + Double(levels[index]) * 0.5 : 0.3))
                    .frame(maxWidth: .infinity)
                    .frame(height: isActive ? levels[index] * 30 : 4)
                    .animation(
                        .easeInOut(duration: 0.15).delay(Double(index) * 0.01),
                        value: levels[index]
                    )
            }
        }
        .onAppear { if isActive { startAnimating() } }
        .onChange(of: isActive) { _, active in
            if active { startAnimating() }
        }
    }

    private func startAnimating() {
        guard isActive else { return }
        Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { timer in
            guard isActive else {
                timer.invalidate()
                return
            }
            withAnimation {
                levels = (0..<barCount).map { _ in CGFloat.random(in: 0.2...1.0) }
            }
        }
    }
}
