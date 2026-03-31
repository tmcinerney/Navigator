import SwiftUI

/// A waveform visualizer driven by real audio levels.
/// Uses continuous TimelineView animation with time-based sine waves,
/// scaled by the current audio amplitude for organic, responsive motion.
struct WaveformView: View {
    let isActive: Bool
    let level: CGFloat
    let barCount: Int

    // AIDEV-NOTE: Two sets of scattered phase offsets at different frequencies
    // prevent the single-traveling-wave look. Golden ratio spacing ensures
    // adjacent bars never move in lockstep.
    private let phases1: [Double]
    private let phases2: [Double]

    /// Smoothed display level — fast attack, slow decay.
    @State private var displayLevel: CGFloat = 0

    private let minHeight: CGFloat = 4
    private let maxHeight: CGFloat = 30
    /// Below this amplitude, bars stay at minHeight (filters background noise)
    private let noiseFloor: CGFloat = 0.06

    init(isActive: Bool, level: CGFloat = 0, barCount: Int = 24) {
        self.isActive = isActive
        self.level = level
        self.barCount = barCount
        // Golden ratio scatter — non-sequential so no visible traveling wave
        let phi = 1.618033988749895
        self.phases1 = (0..<barCount).map { Double($0) * phi * 2.4 }
        self.phases2 = (0..<barCount).map { Double($0) * phi * 1.7 + 3.1 }
    }

    var body: some View {
        // AIDEV-NOTE: TimelineView at 60fps drives continuous wave motion.
        // The audio level only controls amplitude — wave movement is time-based,
        // so it never looks like it's "scrolling" in discrete steps.
        TimelineView(.animation(minimumInterval: 0.016)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2) {
                ForEach(0..<barCount, id: \.self) { index in
                    let height = barHeight(for: index, at: time)
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(Color.green.opacity(isActive && displayLevel > noiseFloor ? 0.5 + Double(height / maxHeight) * 0.5 : 0.3))
                        .frame(maxWidth: .infinity)
                        .frame(height: height)
                }
            }
        }
        .onChange(of: level) { _, newLevel in
            // EMA smoothing: fast attack, slow decay
            if newLevel > displayLevel {
                displayLevel = 0.5 * newLevel + 0.5 * displayLevel
            } else {
                displayLevel = 0.1 * newLevel + 0.9 * displayLevel
            }
            if displayLevel < noiseFloor * 0.5 { displayLevel = 0 }
        }
    }

    private func barHeight(for index: Int, at time: Double) -> CGFloat {
        guard isActive, displayLevel > noiseFloor else { return minHeight }

        // Compress dynamic range — pow(x, 0.6) boosts mid-range levels
        // for more dramatic peaks while the noise floor filters quiet input
        let amplitude = max(0, min(1, pow(Double(displayLevel), 0.6)))

        // Two sine waves at different frequencies, mixed together.
        // This breaks the single-wave traveling pattern.
        let wave1 = sin(time * 7.0 + phases1[index]) * 0.5 + 0.5
        let wave2 = sin(time * 11.0 + phases2[index]) * 0.5 + 0.5
        let wave = wave1 * 0.6 + wave2 * 0.4

        // Center emphasis — middle bars are taller, edges are ~60% height
        let centerDistance = abs(Double(index) - Double(barCount) / 2) / Double(barCount / 2)
        let centerBoost = 1.0 - (centerDistance * 0.4)

        return max(minHeight, minHeight + CGFloat(amplitude * wave * centerBoost) * (maxHeight - minHeight))
    }
}
