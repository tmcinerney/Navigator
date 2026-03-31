import SwiftUI
import AVFoundation
import Combine
import ScreenCaptureKit

/// Tabbed settings window for Navigator.
struct SettingsView: View {
    @Bindable var coordinator: AppCoordinator
    var hotkeyManager: HotkeyManager?

    var body: some View {
        TabView {
            GeneralTab()
                .tabItem { Label("General", systemImage: "gear") }

            APITab(coordinator: coordinator)
                .tabItem { Label("API", systemImage: "key") }

            AudioTab()
                .tabItem { Label("Audio", systemImage: "speaker.wave.2") }

            ScreenTab()
                .tabItem { Label("Screen", systemImage: "display") }

            ShortcutsTab(hotkeyManager: hotkeyManager, onShortcutChanged: { hotkeyManager?.reload() })
                .tabItem { Label("Shortcuts", systemImage: "keyboard") }

            PersonalityTab(coordinator: coordinator)
                .tabItem { Label("Personality", systemImage: "person.crop.circle") }
        }
        .frame(width: 480, height: 420)
    }
}

// MARK: - General Tab

struct GeneralTab: View {
    @AppStorage("launchAtLogin") private var launchAtLogin = false
    @AppStorage("showPanelOnStartup") private var showPanelOnStartup = true
    @AppStorage("defaultPanelState") private var defaultPanelState = "pill"
    @AppStorage("defaultTranscriptOn") private var defaultTranscriptOn = false

    @State private var micStatus: PermissionStatus = .unknown
    @State private var axStatus: PermissionStatus = .unknown
    @State private var screenStatus: PermissionStatus = .unknown

    var body: some View {
        Form {
            Section("Permissions") {
                PermissionRow(
                    name: "Microphone",
                    icon: "mic.fill",
                    status: micStatus,
                    onRequest: requestMicrophone,
                    onOpenSettings: { openSettings("com.apple.preference.security?Privacy_Microphone") }
                )

                PermissionRow(
                    name: "Accessibility",
                    icon: "accessibility",
                    status: axStatus,
                    onRequest: requestAccessibility,
                    onOpenSettings: { openSettings("com.apple.preference.security?Privacy_Accessibility") }
                )

                PermissionRow(
                    name: "Screen Recording",
                    icon: "rectangle.on.rectangle",
                    status: screenStatus,
                    onRequest: requestScreenCapture,
                    onOpenSettings: { openSettings("com.apple.preference.security?Privacy_ScreenCapture") }
                )
            }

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
        .onAppear { refreshPermissions() }
        .onReceive(Timer.publish(every: 1.0, on: .main, in: .common).autoconnect()) { _ in
            refreshPermissions()
        }
    }

    private func refreshPermissions() {
        // Microphone
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: micStatus = .granted
        case .denied, .restricted: micStatus = .denied
        case .notDetermined: micStatus = .notRequested
        @unknown default: micStatus = .unknown
        }

        // Accessibility
        axStatus = AXIsProcessTrusted() ? .granted : .notRequested

        // Screen capture
        screenStatus = CGPreflightScreenCaptureAccess() ? .granted : .notRequested
    }

    private func requestMicrophone() {
        AVCaptureDevice.requestAccess(for: .audio) { _ in
            Task { @MainActor in refreshPermissions() }
        }
    }

    private func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeRetainedValue(): true] as CFDictionary
        AXIsProcessTrustedWithOptions(options)
        // Delay refresh — user needs time to approve
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            refreshPermissions()
        }
    }

    private func requestScreenCapture() {
        CGRequestScreenCaptureAccess()
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            refreshPermissions()
        }
    }

    private func openSettings(_ urlString: String) {
        if let url = URL(string: "x-apple.systempreferences:\(urlString)") {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - Permission Helpers

enum PermissionStatus {
    case unknown, notRequested, granted, denied
}

struct PermissionRow: View {
    let name: String
    let icon: String
    let status: PermissionStatus
    let onRequest: () -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        HStack {
            Label(name, systemImage: icon)

            Spacer()

            switch status {
            case .granted:
                Label("Granted", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
            case .denied:
                HStack(spacing: 8) {
                    Label("Denied", systemImage: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                    Button("Open Settings") { onOpenSettings() }
                        .font(.caption)
                }
            case .notRequested:
                Button("Request") { onRequest() }
                    .font(.caption)
            case .unknown:
                Label("Unknown", systemImage: "questionmark.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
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

// MARK: - Screen Tab

struct ScreenTab: View {
    @AppStorage("captureWidth") private var captureWidth = 768
    @AppStorage("jpegQuality") private var jpegQuality = 0.8
    @AppStorage("screenShareMode") private var screenShareMode = "onDemand"
    @AppStorage("autoSendInterval") private var autoSendInterval = 5.0
    @AppStorage("autoSendWaitsForTurn") private var autoSendWaitsForTurn = false

    private let resolutionPresets: [(label: String, width: Int, tokens: Int)] = [
        ("768\u{00D7}432 (Token-efficient)", 768, 258),
        ("1024\u{00D7}576 (Balanced)", 1024, 770),
        ("1280\u{00D7}720 (HD)", 1280, 1026),
        ("1920\u{00D7}1080 (Full HD)", 1920, 1794),
    ]

    private var currentTokensPerFrame: Int {
        resolutionPresets.first { $0.width == captureWidth }?.tokens ?? 258
    }

    /// Estimated frames available in a 30-minute session (~68K tokens for images)
    private var estimatedFrameBudget: Int {
        guard currentTokensPerFrame > 0 else { return 0 }
        return 68_000 / currentTokensPerFrame
    }

    var body: some View {
        Form {
            Section("Video Frames") {
                Picker("Mode", selection: $screenShareMode) {
                    Text("On-demand").tag("onDemand")
                    Text("Auto (change detection)").tag("auto")
                }

                if screenShareMode == "onDemand" {
                    Text("Screenshots sent only when you ask (voice command or button). Most token-efficient.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Screenshots sent automatically when screen content changes. Uses more tokens but gives continuous visual context.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if screenShareMode == "auto" {
                    HStack {
                        Text("Min interval")
                        Slider(value: $autoSendInterval, in: 3...30, step: 1)
                        Text("\(Int(autoSendInterval))s")
                            .font(.caption)
                            .frame(width: 30, alignment: .trailing)
                    }

                    Toggle("Wait for model to finish speaking", isOn: $autoSendWaitsForTurn)

                    Text("When enabled, auto-sent frames wait until the model finishes its current turn. On-demand sends (button or voice command) always send immediately.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Capture Quality") {
                Picker("Resolution", selection: $captureWidth) {
                    ForEach(resolutionPresets, id: \.width) { preset in
                        Text("\(preset.label) — ~\(preset.tokens) tokens").tag(preset.width)
                    }
                }

                Text("~\(currentTokensPerFrame) tokens/frame · ~\(estimatedFrameBudget) frames per 30-min session")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack {
                    Text("JPEG quality")
                    Slider(value: $jpegQuality, in: 0.3...1.0, step: 0.1)
                    Text("\(Int(jpegQuality * 100))%")
                        .font(.caption)
                        .frame(width: 35, alignment: .trailing)
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Shortcuts Tab

struct ShortcutsTab: View {
    var hotkeyManager: HotkeyManager?
    var onShortcutChanged: (() -> Void)?

    var body: some View {
        Form {
            Section("Global Keyboard Shortcuts") {
                ShortcutRecorderView(
                    label: "Pause / Resume",
                    defaultCombo: .defaultMuteToggle,
                    userDefaultsKey: KeyCombo.muteToggleKey,
                    hotkeyManager: hotkeyManager,
                    onChange: onShortcutChanged
                )

                ShortcutRecorderView(
                    label: "Toggle Screen Share",
                    defaultCombo: .defaultScreenToggle,
                    userDefaultsKey: KeyCombo.screenToggleKey,
                    hotkeyManager: hotkeyManager,
                    onChange: onShortcutChanged
                )

                ShortcutRecorderView(
                    label: "Toggle Panel",
                    defaultCombo: .defaultPanelToggle,
                    userDefaultsKey: KeyCombo.panelToggleKey,
                    hotkeyManager: hotkeyManager,
                    onChange: onShortcutChanged
                )

                ShortcutRecorderView(
                    label: "Toggle Session",
                    defaultCombo: .defaultSessionToggle,
                    userDefaultsKey: KeyCombo.sessionToggleKey,
                    hotkeyManager: hotkeyManager,
                    onChange: onShortcutChanged
                )
            }

            Section {
                Text("Global shortcuts work when any app is focused. Requires Accessibility permission (see General tab).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
                        Text(coordinator.defaultPersona)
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

                    Text(systemInstruction.isEmpty ? "Using default" : "Custom persona")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Persona")
            } footer: {
                Text("Customize personality and tone. Leave blank for default. Core instructions (screen context, language, anti-hallucination) are always included automatically.")
            }
        }
        .formStyle(.grouped)
    }
}
