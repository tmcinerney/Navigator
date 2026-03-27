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

            Spacer()

            Text("Navi")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))

            Spacer()

            // Collapse chevron
            Button(action: { coordinator.collapsePanel() }) {
                Image(systemName: "chevron.up")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.4))
            }
            .buttonStyle(.plain)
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
                    .background(.white.opacity(0.06))
                    .padding(.horizontal, 8)
                    .padding(.top, 8)

                TranscriptView(transcript: coordinator.transcript)
                    .frame(maxHeight: 150)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(.black.opacity(0.3))
        )
    }

    // MARK: - Controls Row

    private var controlsRow: some View {
        HStack {
            HStack(spacing: 10) {
                // Mic
                ControlButton(
                    systemName: coordinator.isMuted ? "mic.slash.fill" : "mic.fill",
                    isActive: !coordinator.isMuted,
                    activeColor: .white,
                    action: { coordinator.toggleMute() }
                )

                // Screen share (placeholder — Phase 3)
                ControlButton(
                    systemName: "display",
                    isActive: false,
                    activeColor: .green,
                    action: { /* Phase 3 */ }
                )

                // Transcript toggle
                ControlButton(
                    systemName: "text.bubble",
                    isActive: coordinator.isTranscriptVisible,
                    activeColor: .blue,
                    action: { coordinator.toggleTranscript() }
                )
            }

            Spacer()

            // Stop / Start toggle
            ControlButton(
                systemName: coordinator.sessionState == .connected ? "stop.fill" : "play.fill",
                isActive: true,
                activeColor: coordinator.sessionState == .connected ? .red : .green,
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
