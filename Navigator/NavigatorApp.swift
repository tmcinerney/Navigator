import SwiftUI
import Combine

@main
struct NavigatorApp: App {

    @State private var coordinator: AppCoordinator
    @State private var panelController: FloatingPanelController?
    @State private var hotkeyManager: HotkeyManager?
    @AppStorage("showPanelOnStartup") private var showPanelOnStartup = true

    init() {
        let coord = AppCoordinator()

        // AIDEV-NOTE: Read directly from UserDefaults since @AppStorage isn't
        // available in init. Default true when key hasn't been set yet.
        let defaults = UserDefaults.standard

        // Apply default panel state from settings
        let defaultState = defaults.string(forKey: "defaultPanelState") ?? "pill"
        let transcriptOn = defaults.bool(forKey: "defaultTranscriptOn")
        coord.isTranscriptVisible = transcriptOn
        switch defaultState {
        case "expanded":
            coord.panelState = transcriptOn ? .expandedWithTranscript : .expanded
        default:
            coord.panelState = .pill
        }

        _coordinator = State(initialValue: coord)

        // AIDEV-NOTE: Defer hotkey registration until after the run loop is active.
        // Registering NSEvent monitors during init() can interfere with event dispatch.
        let hkm = HotkeyManager(coordinator: coord)
        _hotkeyManager = State(initialValue: hkm)
        DispatchQueue.main.async {
            hkm.start()
        }

        let showOnStartup = defaults.object(forKey: "showPanelOnStartup") as? Bool ?? true
        if showOnStartup {
            let panel = FloatingPanelController(coordinator: coord)
            _panelController = State(initialValue: panel)
            DispatchQueue.main.async {
                panel.orderFront(nil)
            }
        }
    }

    var body: some Scene {
        // Menubar
        MenuBarExtra("Navigator", systemImage: "waveform.circle") {
            Text("\(coordinator.assistantName) — \(statusText)")
                .onReceive(NotificationCenter.default.publisher(for: .naviTogglePanel)) { _ in
                    togglePanel()
                }

            Divider()

            Button("Toggle Panel") {
                togglePanel()
            }

            Divider()

            if coordinator.screenCapture.isCapturing {
                Button("Stop Sharing (\(coordinator.screenCapture.shareDescription))") {
                    Task { await coordinator.stopScreenShare() }
                }
            } else {
                Button("Share Screen...") {
                    Task { await coordinator.startScreenShare() }
                }
                .disabled(coordinator.sessionState != .connected && coordinator.sessionState != .paused)
            }

            SettingsLink {
                Text("Settings...")
            }

            Divider()

            Button("Quit \(coordinator.assistantName)") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        }

        // Settings window
        Settings {
            SettingsView(coordinator: coordinator, hotkeyManager: hotkeyManager)
        }
    }

    private var statusText: String {
        switch coordinator.sessionState {
        case .disconnected: return "Disconnected"
        case .connecting: return "Connecting..."
        case .connected: return "Connected"
        case .paused: return "Paused"
        case .reconnecting: return "Reconnecting..."
        case .error(let msg): return "Error: \(msg)"
        }
    }

    private func togglePanel() {
        if let panel = panelController, panel.isVisible {
            panel.orderOut(nil)
        } else {
            if panelController == nil {
                panelController = FloatingPanelController(coordinator: coordinator)
            }
            panelController?.orderFront(nil)
        }
    }


}
