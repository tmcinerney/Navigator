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
            WaveformView(isActive: coordinator.sessionState == .connected, barCount: 20)
                .frame(height: 20)

            // Controls
            HStack(spacing: 6) {
                // Mic toggle
                Button(action: { coordinator.toggleMute() }) {
                    Image(systemName: coordinator.audioCapture.isCapturing ? "mic.fill" : "mic.slash.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.7))
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(.white.opacity(0.1)))
                }
                .buttonStyle(.plain)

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
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(width: 240)
    }
}
