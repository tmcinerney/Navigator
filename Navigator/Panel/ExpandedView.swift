import SwiftUI

/// The expanded floating panel view with waveform, optional transcript, and controls.
struct ExpandedView: View {
    @Bindable var coordinator: AppCoordinator

    var body: some View {
        VStack(spacing: 12) {
            // Header
            header

            // Dark box — waveform (+ transcript when toggled)
            darkBox

            // Controls row
            controlsRow
        }
        .padding(16)
        .frame(width: coordinator.panelState == .expandedWithTranscript ? 300 : 280)
    }

    // MARK: - Header

    private var header: some View {
        HStack {
            HStack(spacing: 8) {
                StatusDot(state: coordinator.sessionState)
                Text(statusLabel)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(statusLabelColor)
            }

            if coordinator.screenCapture.isCapturing {
                HStack(spacing: 4) {
                    Image(systemName: "display")
                        .font(.system(size: 9))
                        .foregroundStyle(.green.opacity(0.7))
                    Text(coordinator.screenCapture.shareDescription)
                        .font(.system(size: 9))
                        .foregroundStyle(.green.opacity(0.5))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }

            Spacer()

            // Collapse chevron
            Button(action: { coordinator.collapsePanel() }) {
                Image(systemName: "chevron.up")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(.primary.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .help("Collapse to pill")
        }
    }

    // MARK: - Dark Box (Waveform + Transcript)

    private var darkBox: some View {
        VStack(spacing: 0) {
            // Waveform — always present
            WaveformView(
                isActive: coordinator.sessionState == .connected,
                level: coordinator.activeAudioLevel,
                barCount: 24
            )
            .frame(height: coordinator.panelState == .expandedWithTranscript ? 28 : 36)
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, coordinator.panelState == .expandedWithTranscript ? 0 : 12)

            // Separator + Transcript (when visible)
            if coordinator.panelState == .expandedWithTranscript {
                Divider()
                    .background(.primary.opacity(0.06))
                    .padding(.horizontal, 8)
                    .padding(.top, 8)

                TranscriptView(transcript: coordinator.transcript, assistantName: coordinator.assistantName)
                    .frame(minHeight: 80, maxHeight: 150)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(.primary.opacity(0.06))
        )
    }

    // MARK: - Controls Row

    private var controlsRow: some View {
        HStack {
            HStack(spacing: 10) {
                // Stop — secondary, left side, only when session active
                if isSessionActive {
                    ControlButton(
                        systemName: "stop.fill",
                        isActive: true,
                        activeColor: .red,
                        tooltip: "Stop session",
                        action: {
                            Task { await coordinator.stopSession() }
                        }
                    )
                }

                // Screen share — requires active session to start, always allows stop
                ControlButton(
                    systemName: "display",
                    isActive: coordinator.screenCapture.isCapturing,
                    activeColor: .green,
                    tooltip: coordinator.screenCapture.isCapturing
                        ? "Stop sharing: \(coordinator.screenCapture.shareDescription)"
                        : isSessionActive ? "Share screen" : "Start a session first",
                    isEnabled: isSessionActive || coordinator.screenCapture.isCapturing,
                    action: {
                        Task { await coordinator.toggleScreenShare() }
                    }
                )

                // Transcript toggle
                ControlButton(
                    systemName: "text.bubble",
                    isActive: coordinator.isTranscriptVisible,
                    activeColor: .blue,
                    tooltip: coordinator.isTranscriptVisible ? "Hide transcript" : "Show transcript",
                    action: { coordinator.toggleTranscript() }
                )
            }

            Spacer()

            // Play / Pause — primary button, always on the right
            ControlButton(
                systemName: primaryButtonIcon,
                isActive: true,
                activeColor: primaryButtonColor,
                tooltip: primaryButtonTooltip,
                action: {
                    Task {
                        switch coordinator.sessionState {
                        case .connected:
                            coordinator.pauseSession()
                        case .paused:
                            await coordinator.resumeSession()
                        default:
                            await coordinator.startSession()
                        }
                    }
                }
            )
        }
    }

    // MARK: - Primary Button

    private var primaryButtonIcon: String {
        switch coordinator.sessionState {
        case .connected: return "pause.fill"
        case .paused: return "play.fill"
        default: return "play.fill"
        }
    }

    private var primaryButtonColor: Color {
        switch coordinator.sessionState {
        case .connected: return .primary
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

    // MARK: - Helpers

    /// Whether the session is active (connected or paused).
    private var isSessionActive: Bool {
        coordinator.sessionState == .connected || coordinator.sessionState == .paused
    }

    private var statusLabel: String {
        switch coordinator.sessionState {
        case .disconnected: return "Disconnected"
        case .connecting: return "Connecting..."
        case .connected: return "Listening"
        case .paused: return "Paused"
        case .reconnecting: return "Reconnecting..."
        case .error: return "Error"
        }
    }

    private var statusLabelColor: Color {
        switch coordinator.sessionState {
        case .disconnected: return .secondary
        case .connecting: return .yellow
        case .connected: return .green
        case .paused: return .blue
        case .reconnecting: return .orange
        case .error: return .red
        }
    }
}
