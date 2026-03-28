import SwiftUI

/// The floating pill UI — compact view showing status, waveform, and controls.
/// Tap to expand to the full panel.
struct PillView: View {
    @Bindable var coordinator: AppCoordinator

    var body: some View {
        HStack(spacing: 10) {
            // Status dot
            StatusDot(state: coordinator.sessionState)

            // Waveform
            WaveformView(isActive: coordinator.sessionState == .connected, level: coordinator.activeAudioLevel, barCount: 20)
                .frame(height: 20)

            // Expand
            Button(action: { coordinator.expandPanel() }) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(.primary.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .help("Expand panel")

            // Controls
            HStack(spacing: 6) {
                // Mic toggle
                Button(action: { coordinator.toggleMute() }) {
                    Image(systemName: coordinator.isMuted ? "mic.slash.fill" : "mic.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(.primary.opacity(0.1)))
                }
                .buttonStyle(.plain)
                .help(coordinator.isMuted ? "Unmute microphone" : "Mute microphone")

                // Stop / Start
                Button(action: {
                    Task {
                        if coordinator.sessionState == .connected {
                            await coordinator.stopSession()
                        } else {
                            await coordinator.startSession()
                        }
                    }
                }) {
                    Image(systemName: coordinator.sessionState == .connected ? "stop.fill" : "play.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(coordinator.sessionState == .connected ? .red : .green)
                        .frame(width: 24, height: 24)
                        .background(
                            Circle().fill(
                                coordinator.sessionState == .connected
                                    ? Color.red.opacity(0.15)
                                    : Color.green.opacity(0.15)
                            )
                        )
                }
                .buttonStyle(.plain)
                .help(coordinator.sessionState == .connected ? "Stop session" : "Start session")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(width: 240)
    }
}
