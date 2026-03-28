import SwiftUI

/// A waveform visualizer driven by real audio levels.
/// Shows organic bar animation scaled by normalized RMS audio level from capture or playback.
struct WaveformView: View {
    let isActive: Bool
    let level: CGFloat
    let barCount: Int

    // AIDEV-NOTE: Phase advances each time level changes, creating organic wave movement.
    // No timer needed — audio data updates at ~10Hz, which is plenty for smooth animation.
    @State private var phase: Double = 0

    /// Smoothed display level — fast attack, slow decay prevents jarring drops
    /// when switching between mic and playback or at end of speech.
    @State private var displayLevel: CGFloat = 0

    init(isActive: Bool, level: CGFloat = 0, barCount: Int = 24) {
        self.isActive = isActive
        self.level = level
        self.barCount = barCount
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<barCount, id: \.self) { index in
                let height = barHeight(for: index)
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.green.opacity(isActive ? 0.5 + Double(height) * 0.5 : 0.3))
                    .frame(maxWidth: .infinity)
                    .frame(height: isActive ? height * 30 : 4)
                    .animation(.easeInOut(duration: 0.12), value: displayLevel)
            }
        }
        .onChange(of: level) { _, newLevel in
            phase += 0.5
            // EMA smoothing: fast attack, very slow decay
            if newLevel > displayLevel {
                displayLevel = 0.5 * newLevel + 0.5 * displayLevel
            } else {
                displayLevel = 0.1 * newLevel + 0.9 * displayLevel
            }
            // Snap to zero when very low to avoid lingering ghost bars
            if displayLevel < 0.02 { displayLevel = 0 }
        }
    }

    private func barHeight(for index: Int) -> CGFloat {
        guard isActive, displayLevel > 0.02 else { return 0.15 }

        // Base boost: even quiet speech produces noticeable bars
        let boosted = 0.15 + displayLevel * 0.85

        // Animated wave pattern — phase advances with each level update
        let wave = sin(Double(index) * 0.8 + phase)
        let variation = CGFloat(0.5 + 0.5 * wave)

        return max(boosted * (0.3 + 0.7 * variation), 0.12)
    }
}
