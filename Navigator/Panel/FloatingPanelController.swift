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


        // AIDEV-NOTE: Use a plain NSView as the clip container. NSVisualEffectView
        // doesn't reliably clip subviews via masksToBounds, and NSHostingView draws
        // its own opaque background that leaks outside rounded corners. A wrapper
        // NSView with masksToBounds clips everything cleanly.
        let clipView = NSView()
        clipView.wantsLayer = true
        clipView.layer?.cornerRadius = 24 // pill radius by default
        clipView.layer?.masksToBounds = true

        // Vibrancy background
        let visualEffect = NSVisualEffectView()
        visualEffect.material = .hudWindow
        visualEffect.blendingMode = .behindWindow
        visualEffect.state = .active
        visualEffect.translatesAutoresizingMaskIntoConstraints = false

        // Host SwiftUI content
        let panelContent = PanelContentView(coordinator: coordinator)
        let hostingView = NSHostingView(rootView: panelContent)
        hostingView.translatesAutoresizingMaskIntoConstraints = false

        clipView.addSubview(visualEffect)
        clipView.addSubview(hostingView)
        NSLayoutConstraint.activate([
            visualEffect.topAnchor.constraint(equalTo: clipView.topAnchor),
            visualEffect.bottomAnchor.constraint(equalTo: clipView.bottomAnchor),
            visualEffect.leadingAnchor.constraint(equalTo: clipView.leadingAnchor),
            visualEffect.trailingAnchor.constraint(equalTo: clipView.trailingAnchor),

            hostingView.topAnchor.constraint(equalTo: clipView.topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: clipView.bottomAnchor),
            hostingView.leadingAnchor.constraint(equalTo: clipView.leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: clipView.trailingAnchor),
        ])

        contentView = clipView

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

    /// Nudge the panel so it stays fully within the visible screen area.
    func clampToScreen() {
        guard let screen = screen ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        var origin = frame.origin

        // Clamp horizontally
        if origin.x + frame.width > visible.maxX {
            origin.x = visible.maxX - frame.width
        }
        if origin.x < visible.minX {
            origin.x = visible.minX
        }

        // Clamp vertically (macOS origin is bottom-left)
        if origin.y < visible.minY {
            origin.y = visible.minY
        }
        if origin.y + frame.height > visible.maxY {
            origin.y = visible.maxY - frame.height
        }

        if origin != frame.origin {
            setFrameOrigin(origin)
        }
    }

    /// Update the corner radius to match the current panel state.
    func updateCornerRadius(for state: PanelState) {
        guard let clipLayer = contentView?.layer else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.3
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            clipLayer.cornerRadius = state == .pill ? 24 : 14
        }
    }
}

// MARK: - Notification Name

extension Notification.Name {
    static let naviCollapsePanel = Notification.Name("naviCollapsePanel")
    static let naviTogglePanel = Notification.Name("naviTogglePanel")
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
            guard let panel = NSApp.windows.first(where: { $0 is FloatingPanelController }) as? FloatingPanelController else { return }
            panel.updateCornerRadius(for: newState)

            // After SwiftUI resizes the content, ensure the panel stays on-screen
            DispatchQueue.main.async {
                panel.clampToScreen()
            }
        }
    }
}
