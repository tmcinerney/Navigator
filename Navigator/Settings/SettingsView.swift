import SwiftUI

/// Tabbed settings window for Navigator.
struct SettingsView: View {
    @Bindable var coordinator: AppCoordinator

    var body: some View {
        TabView {
            GeneralTab()
                .tabItem { Label("General", systemImage: "gear") }

            APITab(coordinator: coordinator)
                .tabItem { Label("API", systemImage: "key") }

            AudioTab()
                .tabItem { Label("Audio", systemImage: "speaker.wave.2") }

            PersonalityTab(coordinator: coordinator)
                .tabItem { Label("Personality", systemImage: "person.crop.circle") }
        }
        .frame(width: 450, height: 300)
    }
}

// MARK: - General Tab

struct GeneralTab: View {
    @AppStorage("launchAtLogin") private var launchAtLogin = false
    @AppStorage("showPanelOnStartup") private var showPanelOnStartup = true
    @AppStorage("defaultPanelState") private var defaultPanelState = "pill"
    @AppStorage("defaultTranscriptOn") private var defaultTranscriptOn = false

    var body: some View {
        Form {
            Toggle("Launch at login", isOn: $launchAtLogin)
            Toggle("Show panel on startup", isOn: $showPanelOnStartup)

            Picker("Default panel state", selection: $defaultPanelState) {
                Text("Pill").tag("pill")
                Text("Expanded").tag("expanded")
            }

            Toggle("Show transcript by default", isOn: $defaultTranscriptOn)
        }
        .padding()
    }
}

// MARK: - API Tab

struct APITab: View {
    @Bindable var coordinator: AppCoordinator
    @State private var apiKeyInput: String = ""

    var body: some View {
        Form {
            Section {
                HStack {
                    SecureField("Gemini API Key", text: $apiKeyInput)
                        .textFieldStyle(.roundedBorder)

                    Button("Save") {
                        coordinator.authProvider.setAPIKey(apiKeyInput)
                    }
                    .disabled(apiKeyInput.isEmpty)
                }

                if coordinator.authProvider.isAuthenticated {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.system(size: 12))
                        Text("API key configured")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Authentication")
            }

            Section {
                Text("Vertex AI (gcloud) support will be added in a future update.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Vertex AI")
            }
        }
        .padding()
        .onAppear {
            apiKeyInput = coordinator.authProvider.apiKey ?? ""
        }
    }
}

// MARK: - Audio Tab

struct AudioTab: View {
    @AppStorage("selectedVoice") private var selectedVoice = "Puck"

    private let voices = ["Puck", "Charon", "Kore", "Aoede", "Fenrir", "Leda"]

    var body: some View {
        Form {
            Picker("Voice", selection: $selectedVoice) {
                ForEach(voices, id: \.self) { voice in
                    Text(voice).tag(voice)
                }
            }

            Section {
                Text("Audio device selection will be added in a future update.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Devices")
            }
        }
        .padding()
    }
}

// MARK: - Personality Tab

struct PersonalityTab: View {
    @Bindable var coordinator: AppCoordinator
    @AppStorage("systemInstruction") private var systemInstruction = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("System Instruction")
                .font(.headline)

            Text("Customize how Navi behaves. Leave blank to use the default.")
                .font(.caption)
                .foregroundStyle(.secondary)

            TextEditor(text: $systemInstruction)
                .font(.system(size: 12, design: .monospaced))
                .frame(minHeight: 120)
                .border(.separator)

            HStack {
                Button("Reset to Default") {
                    systemInstruction = coordinator.defaultSystemInstruction
                }

                Spacer()

                if systemInstruction.isEmpty {
                    Text("Using default instruction")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding()
        .onAppear {
            if systemInstruction.isEmpty {
                systemInstruction = coordinator.defaultSystemInstruction
            }
        }
    }
}
