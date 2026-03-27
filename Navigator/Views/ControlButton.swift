import SwiftUI

/// A circular control button with an SF Symbol icon.
struct ControlButton: View {
    let systemName: String
    let isActive: Bool
    var activeColor: Color = .green
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isActive ? activeColor : .white.opacity(0.7))
                .frame(width: 36, height: 36)
                .background(
                    Circle()
                        .fill(isActive ? activeColor.opacity(0.15) : .white.opacity(0.08))
                )
                .overlay(
                    Circle()
                        .strokeBorder(
                            isActive ? activeColor.opacity(0.3) : .clear,
                            lineWidth: 1
                        )
                )
        }
        .buttonStyle(.plain)
    }
}
