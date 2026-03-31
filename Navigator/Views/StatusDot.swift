import SwiftUI

/// Animated status dot that changes color based on session state.
struct StatusDot: View {
    let state: AppCoordinator.SessionState

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .shadow(color: color.opacity(0.6), radius: 4)
    }

    private var color: Color {
        switch state {
        case .disconnected: return .gray
        case .connecting: return .yellow
        case .connected: return .green
        case .paused: return .blue
        case .reconnecting: return .orange
        case .error: return .red
        }
    }
}
