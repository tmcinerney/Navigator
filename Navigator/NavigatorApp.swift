import SwiftUI

@main
struct NavigatorApp: App {

    @State private var coordinator: AppCoordinator
    @State private var panelController: FloatingPanelController?
    @AppStorage("showPanelOnStartup") private var showPanelOnStartup = true

    init() {
        let coord = AppCoordinator()
        _coordinator = State(initialValue: coord)

        // AIDEV-NOTE: Read directly from UserDefaults since @AppStorage isn't
        // available in init. Default true when key hasn't been set yet.
        let showOnStartup = UserDefaults.standard.object(forKey: "showPanelOnStartup") as? Bool ?? true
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
            VStack(alignment: .leading, spacing: 8) {
                Text("Navi")
                    .font(.headline)

                Divider()

                if coordinator.authProvider.isAuthenticated {
                    Text("Status: \(statusText)")
                        .font(.caption)

                    Button(coordinator.sessionState == .connected ? "Stop Session" : "Start Session") {
                        Task {
                            if coordinator.sessionState == .connected {
                                await coordinator.stopSession()
                            } else {
                                await coordinator.startSession()
                            }
                        }
                    }

                    Divider()

                    Button(coordinator.isMuted ? "Unmute Mic" : "Mute Mic") {
                        coordinator.toggleMute()
                    }
                } else {
                    Text("No API key configured")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Divider()

                Button("Show Panel") {
                    showPanel()
                }

                SettingsLink {
                    Text("Settings...")
                }
                .simultaneousGesture(TapGesture().onEnded {
                    // Bring the app to the front so the settings window is visible
                    // even if it's already open behind other windows
                    NSApp.activate(ignoringOtherApps: true)
                })

                Button("Set API Key...") {
                    promptForAPIKey()
                }

                Divider()

                Button("Quit") {
                    NSApplication.shared.terminate(nil)
                }
            }
            .padding(8)
        }
        .menuBarExtraStyle(.window)

        // Settings window
        Settings {
            SettingsView(coordinator: coordinator)
        }
    }

    private var statusText: String {
        switch coordinator.sessionState {
        case .disconnected: return "Disconnected"
        case .connecting: return "Connecting..."
        case .connected: return "Connected"
        case .error(let msg): return "Error: \(msg)"
        }
    }

    private func showPanel() {
        if panelController == nil {
            panelController = FloatingPanelController(coordinator: coordinator)
        }
        panelController?.orderFront(nil)
    }

    private func promptForAPIKey() {
        let alert = NSAlert()
        alert.messageText = "Enter Gemini API Key"
        alert.informativeText = "Your key will be stored securely in the macOS Keychain."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")

        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        input.placeholderString = "AI..."
        input.stringValue = coordinator.authProvider.apiKey ?? ""
        alert.accessoryView = input

        if alert.runModal() == .alertFirstButtonReturn {
            coordinator.authProvider.setAPIKey(input.stringValue)
        }
    }
}
