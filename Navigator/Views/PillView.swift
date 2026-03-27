import SwiftUI

/// The floating pill UI — minimal view showing status, waveform, and controls.
struct PillView: View {
    @Bindable var coordinator: AppCoordinator

    var body: some View {
        HStack(spacing: 10) {
            // Status dot
            Circle()
                .fill(statusColor)
                .frame(width: 10, height: 10)
                .shadow(color: statusColor.opacity(0.6), radius: 4)

            // Waveform
            WaveformView(isActive: coordinator.sessionState == .connected)
                .frame(height: 20)

            // Controls
            HStack(spacing: 6) {
                // Mic toggle
                Button(action: { coordinator.toggleMute() }) {
                    Image(systemName: coordinator.audioCapture.isCapturing ? "mic.fill" : "mic.slash.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.white)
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
        .background(
            RoundedRectangle(cornerRadius: 24)
                .fill(.ultraThinMaterial)
                .shadow(color: .black.opacity(0.3), radius: 10, y: 5)
        )
        .frame(width: 240)
    }

    private var statusColor: Color {
        switch coordinator.sessionState {
        case .disconnected: return .gray
        case .connecting: return .yellow
        case .connected: return .green
        case .error: return .red
        }
    }
}
