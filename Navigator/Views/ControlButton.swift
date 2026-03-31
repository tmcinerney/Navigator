import SwiftUI

/// A circular control button with an SF Symbol icon.
struct ControlButton: View {
    let systemName: String
    let isActive: Bool
    var activeColor: Color = .green
    var tooltip: String = ""
    var isEnabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(foregroundColor)
                .frame(width: 36, height: 36)
                .background(
                    Circle()
                        .fill(backgroundColor)
                )
                .overlay(
                    Circle()
                        .strokeBorder(
                            isActive && isEnabled ? activeColor.opacity(0.3) : .clear,
                            lineWidth: 1
                        )
                )
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .help(tooltip)
    }

    private var foregroundColor: some ShapeStyle {
        if !isEnabled { return AnyShapeStyle(.tertiary) }
        if isActive { return AnyShapeStyle(activeColor) }
        return AnyShapeStyle(.primary.opacity(0.55))
    }

    private var backgroundColor: some ShapeStyle {
        if !isEnabled { return AnyShapeStyle(.primary.opacity(0.04)) }
        if isActive { return AnyShapeStyle(activeColor.opacity(0.15)) }
        return AnyShapeStyle(.primary.opacity(0.12))
    }
}
