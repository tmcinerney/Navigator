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
        .frame(width: 480, height: 340)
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
            Section("Startup") {
                Toggle("Launch at login", isOn: $launchAtLogin)
                Toggle("Show panel on startup", isOn: $showPanelOnStartup)
            }

            Section("Panel") {
                Picker("Default state", selection: $defaultPanelState) {
                    Text("Pill").tag("pill")
                    Text("Expanded").tag("expanded")
                }
                Toggle("Show transcript by default", isOn: $defaultTranscriptOn)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - API Tab

struct APITab: View {
    @Bindable var coordinator: AppCoordinator
    @State private var apiKeyInput: String = ""

    var body: some View {
        Form {
            Section("Gemini API Key") {
                SecureField("API Key", text: $apiKeyInput)

                HStack {
                    if coordinator.authProvider.isAuthenticated {
                        Label("API key configured", systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }

                    Spacer()

                    Button("Save") {
                        coordinator.authProvider.setAPIKey(apiKeyInput)
                    }
                    .disabled(apiKeyInput.isEmpty)
                }
            }

            Section {
                Text("Vertex AI (gcloud) support coming in a future update.")
                    .foregroundStyle(.secondary)
            } header: {
                Text("Vertex AI")
            }
        }
        .formStyle(.grouped)
        .onAppear {
            apiKeyInput = coordinator.authProvider.apiKey ?? ""
        }
    }
}

// MARK: - Audio Tab

struct AudioTab: View {
    @AppStorage("selectedVoice") private var selectedVoice = "Puck"
    @AppStorage("transcriptionLanguage") private var transcriptionLanguage = ""

    private let voices = ["Puck", "Charon", "Kore", "Aoede", "Fenrir", "Leda"]

    // AIDEV-NOTE: These are BCP 47 language codes supported by Gemini Live transcription.
    private let languages: [(code: String, name: String)] = [
        ("", "System Default"),
        ("en", "English"),
        ("es", "Spanish"),
        ("fr", "French"),
        ("de", "German"),
        ("it", "Italian"),
        ("pt", "Portuguese"),
        ("ja", "Japanese"),
        ("ko", "Korean"),
        ("zh", "Chinese"),
        ("hi", "Hindi"),
        ("ar", "Arabic"),
        ("ru", "Russian"),
    ]

    private var systemLanguageLabel: String {
        let preferred = Locale.preferredLanguages.first ?? "en"
        let code = String(preferred.prefix(2))
        let name = Locale.current.localizedString(forLanguageCode: code) ?? code
        return "System Default (\(name))"
    }

    var body: some View {
        Form {
            Section("Voice") {
                Picker("Voice", selection: $selectedVoice) {
                    ForEach(voices, id: \.self) { voice in
                        Text(voice).tag(voice)
                    }
                }
            }

            Section("Transcription Language") {
                Picker("Language", selection: $transcriptionLanguage) {
                    Text(systemLanguageLabel).tag("")
                    Divider()
                    ForEach(languages.filter { !$0.code.isEmpty }, id: \.code) { lang in
                        Text(lang.name).tag(lang.code)
                    }
                }
            }

            Section {
                Text("Audio device selection coming in a future update.")
                    .foregroundStyle(.secondary)
            } header: {
                Text("Devices")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Personality Tab

struct PersonalityTab: View {
    @Bindable var coordinator: AppCoordinator
    @AppStorage("assistantName") private var assistantName = "Navi"
    @AppStorage("systemInstruction") private var systemInstruction = ""

    var body: some View {
        Form {
            Section("Identity") {
                TextField("Assistant Name", text: $assistantName)
            }

            Section {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $systemInstruction)
                        .font(.system(size: 12, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 100)

                    if systemInstruction.isEmpty {
                        Text(coordinator.defaultSystemInstruction)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 8)
                            .allowsHitTesting(false)
                    }
                }

                HStack {
                    if !systemInstruction.isEmpty {
                        Button("Clear") {
                            systemInstruction = ""
                        }
                    }

                    Spacer()

                    Text(systemInstruction.isEmpty ? "Using default" : "Custom instruction")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("System Instruction")
            } footer: {
                Text("Leave blank to use the default. The identity prefix (\"You are \(assistantName)\") is always prepended automatically.")
            }
        }
        .formStyle(.grouped)
    }
}
