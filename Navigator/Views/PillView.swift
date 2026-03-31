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

            // Controls — stop (secondary, left) then play/pause (primary, right)
            HStack(spacing: 6) {
                // Stop — only shown when session is active, secondary position
                if isSessionActive {
                    Button(action: {
                        Task { await coordinator.stopSession() }
                    }) {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.red.opacity(0.7))
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Color.red.opacity(0.1)))
                    }
                    .buttonStyle(.plain)
                    .help("Stop session")
                }

                // Play / Pause — primary button, always on the right
                Button(action: {
                    Task { await primaryButtonAction() }
                }) {
                    Image(systemName: primaryButtonIcon)
                        .font(.system(size: 10))
                        .foregroundStyle(primaryButtonColor)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(primaryButtonColor.opacity(0.15)))
                }
                .buttonStyle(.plain)
                .help(primaryButtonTooltip)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(width: 240)
    }

    // MARK: - Helpers

    private var isSessionActive: Bool {
        coordinator.sessionState == .connected || coordinator.sessionState == .paused
    }

    private func primaryButtonAction() async {
        switch coordinator.sessionState {
        case .connected:
            coordinator.pauseSession()
        case .paused:
            await coordinator.resumeSession()
        default:
            await coordinator.startSession()
        }
    }

    private var primaryButtonIcon: String {
        switch coordinator.sessionState {
        case .connected: return "pause.fill"
        case .paused: return "play.fill"
        default: return "play.fill"
        }
    }

    private var primaryButtonColor: Color {
        switch coordinator.sessionState {
        case .connected: return .secondary
        case .paused: return .blue
        default: return .green
        }
    }

    private var primaryButtonTooltip: String {
        switch coordinator.sessionState {
        case .connected: return "Pause session"
        case .paused: return "Resume session"
        default: return "Start session"
        }
    }
}
