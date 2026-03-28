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
                // Mic — only highlight when session is active and not muted
                ControlButton(
                    systemName: coordinator.isMuted ? "mic.slash.fill" : "mic.fill",
                    isActive: !coordinator.isMuted && coordinator.sessionState == .connected,
                    activeColor: .primary,
                    tooltip: coordinator.isMuted ? "Unmute microphone" : "Mute microphone",
                    action: { coordinator.toggleMute() }
                )

                // Screen share
                ControlButton(
                    systemName: coordinator.screenCapture.isCapturing ? "display.badge.checkmark" : "display",
                    isActive: coordinator.screenCapture.isCapturing,
                    activeColor: .green,
                    tooltip: coordinator.screenCapture.isCapturing
                        ? "Stop sharing: \(coordinator.screenCapture.shareDescription)"
                        : "Share screen",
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

            // Stop / Start toggle
            ControlButton(
                systemName: coordinator.sessionState == .connected ? "stop.fill" : "play.fill",
                isActive: true,
                activeColor: coordinator.sessionState == .connected ? .red : .green,
                tooltip: coordinator.sessionState == .connected ? "Stop session" : "Start session",
                action: {
                    Task {
                        if coordinator.sessionState == .connected {
                            await coordinator.stopSession()
                        } else {
                            await coordinator.startSession()
                        }
                    }
                }
            )
        }
    }

    // MARK: - Helpers

    private var statusLabel: String {
        switch coordinator.sessionState {
        case .disconnected: return "Disconnected"
        case .connecting: return "Connecting..."
        case .connected: return "Listening"
        case .error: return "Error"
        }
    }

    private var statusLabelColor: Color {
        switch coordinator.sessionState {
        case .disconnected: return .gray
        case .connecting: return .yellow
        case .connected: return .green
        case .error: return .red
        }
    }
}
