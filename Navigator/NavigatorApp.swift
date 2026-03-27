import SwiftUI

@main
struct NavigatorApp: App {

    @State private var coordinator = AppCoordinator()

    var body: some Scene {
        // Menubar icon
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
                } else {
                    Text("No API key configured")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Divider()

                Button("Set API Key...") {
                    promptForAPIKey()
                }

                Button("Quit") {
                    NSApplication.shared.terminate(nil)
                }
            }
            .padding(8)
        }
        .menuBarExtraStyle(.window)

        // Floating pill window
        Window("Navi", id: "pill") {
            PillView(coordinator: coordinator)
                .padding(0)
                .onOpenURL { _ in } // keeps window alive
        }
        .windowStyle(.plain)
        .windowResizability(.contentSize)
        .defaultPosition(.topTrailing)
        .defaultLaunchBehavior(.presented)
    }

    private var statusText: String {
        switch coordinator.sessionState {
        case .disconnected: return "Disconnected"
        case .connecting: return "Connecting..."
        case .connected: return "Connected"
        case .error(let msg): return "Error: \(msg)"
        }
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
