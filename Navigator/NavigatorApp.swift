import SwiftUI

@main
struct NavigatorApp: App {

    @State private var coordinator: AppCoordinator
    @State private var panelController: FloatingPanelController?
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
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Navi")
                        .font(.headline)
                    Spacer()
                    Text(statusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Divider()

                Button(panelController != nil ? "Show Panel" : "Open Panel") {
                    showPanel()
                }
                .keyboardShortcut("p")

                SettingsLink {
                    Text("Settings...")
                }
                .simultaneousGesture(TapGesture().onEnded {
                    NSApp.activate(ignoringOtherApps: true)
                })

                Divider()

                Button("Quit Navi") {
                    NSApplication.shared.terminate(nil)
                }
                .keyboardShortcut("q")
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


}
