import AppKit
import SwiftUI

/// An NSPanel subclass that provides a floating, non-activating, vibrancy-backed
/// window for the Navigator companion panel.
class FloatingPanelController: NSPanel {

    init(coordinator: AppCoordinator) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: 50),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        // Window behavior
        isFloatingPanel = true
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        hidesOnDeactivate = false

        // Follow active Space
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        // Vibrancy background
        let visualEffect = NSVisualEffectView()
        visualEffect.material = .hudWindow
        visualEffect.blendingMode = .behindWindow
        visualEffect.state = .active
        visualEffect.wantsLayer = true
        visualEffect.layer?.cornerRadius = 24 // pill radius by default

        // Host SwiftUI content
        let panelContent = PanelContentView(coordinator: coordinator)
        let hostingView = NSHostingView(rootView: panelContent)
        hostingView.translatesAutoresizingMaskIntoConstraints = false

        visualEffect.addSubview(hostingView)
        NSLayoutConstraint.activate([
            hostingView.topAnchor.constraint(equalTo: visualEffect.topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: visualEffect.bottomAnchor),
            hostingView.leadingAnchor.constraint(equalTo: visualEffect.leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: visualEffect.trailingAnchor),
        ])

        contentView = visualEffect

        // Position: top-right of screen with padding
        if let screen = NSScreen.main {
            let screenRect = screen.visibleFrame
            let x = screenRect.maxX - 260
            let y = screenRect.maxY - 70
            setFrameOrigin(NSPoint(x: x, y: y))
        }

        // Restore saved position
        setFrameAutosaveName("NaviPanel")
    }

    // Allow the panel to become key (for Escape key handling) temporarily
    override var canBecomeKey: Bool { true }

    // Handle Escape to collapse
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            // Post notification for SwiftUI to handle
            NotificationCenter.default.post(name: .naviCollapsePanel, object: nil)
        } else {
            super.keyDown(with: event)
        }
    }

    /// Update the corner radius to match the current panel state.
    func updateCornerRadius(for state: PanelState) {
        guard let visualEffect = contentView as? NSVisualEffectView else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.3
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            visualEffect.layer?.cornerRadius = state == .pill ? 24 : 14
        }
    }
}

// MARK: - Notification Name

extension Notification.Name {
    static let naviCollapsePanel = Notification.Name("naviCollapsePanel")
}

// MARK: - SwiftUI Content

/// Root SwiftUI view hosted inside the NSPanel. Switches between pill and expanded states.
struct PanelContentView: View {
    @Bindable var coordinator: AppCoordinator

    var body: some View {
        Group {
            switch coordinator.panelState {
            case .pill:
                PillView(coordinator: coordinator)
                    .onTapGesture { coordinator.expandPanel() }
                    .transition(.scale(scale: 0.9).combined(with: .opacity))

            case .expanded, .expandedWithTranscript:
                ExpandedView(coordinator: coordinator)
                    .transition(.scale(scale: 0.95).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: coordinator.panelState)
        .onReceive(NotificationCenter.default.publisher(for: .naviCollapsePanel)) { _ in
            coordinator.collapsePanel()
        }
        .onChange(of: coordinator.panelState) { _, newState in
            // Update the NSPanel corner radius to match
            if let panel = NSApp.windows.first(where: { $0 is FloatingPanelController }) as? FloatingPanelController {
                panel.updateCornerRadius(for: newState)
            }
            // Resize window to fit content
            if let panel = NSApp.windows.first(where: { $0 is FloatingPanelController }) {
                // Let SwiftUI drive the size via contentView's intrinsic size
                panel.invalidateShadow()
            }
        }
    }
}
