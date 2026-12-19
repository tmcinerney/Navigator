# Phase 2: Full UI — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the placeholder pill window with a proper NSPanel floating panel that supports three states (pill → expanded → expanded+transcript) with native macOS vibrancy, animations, and a tabbed Settings window.

**Architecture:** An `NSPanel` subclass (`FloatingPanelController`) hosts SwiftUI content via `NSHostingView`. The panel uses `.nonactivatingPanel` style so it never steals focus. SwiftUI manages the three view states internally with animated transitions. The existing `NavigatorApp.swift` is updated to spawn this panel instead of using `Window`.

**Tech Stack:** SwiftUI, AppKit (NSPanel, NSVisualEffectView, NSHostingView), SF Symbols.

**Spec reference:** `docs/design/spec.md` — UI Design section. Mockups in `docs/design/mockups/panel-refined.html` and `panel-unified-box.html`.

**Prerequisite:** Phase 1 complete. Voice conversation works end-to-end. Current state has 8 Swift files in the app target and 21 passing tests.

---

## File Structure

### New Files

```
Navigator/Navigator/
├── Panel/
│   ├── FloatingPanelController.swift  — NSPanel subclass + NSHostingView wrapper
│   ├── PanelState.swift               — Enum for pill/expanded/expandedWithTranscript
│   ├── ExpandedView.swift             — Expanded panel: header, dark box, controls
│   └── TranscriptView.swift           — Scrolling conversation log
├── Views/
│   ├── ControlButton.swift            — Reusable circular control button
│   └── StatusDot.swift                — Animated status indicator
└── Settings/
    └── SettingsView.swift             — Tabbed preferences (General, API, Audio, Personality)
```

### Modified Files

```
Navigator/Navigator/
├── NavigatorApp.swift                 — Remove Window scene, spawn FloatingPanelController
├── AppCoordinator.swift               — Add panelState, settings bindings
├── Views/PillView.swift               — Update to use new components, add click-to-expand
└── Views/WaveformView.swift           — Minor: accept height parameter for compact mode
```

---

## Task 1: Create PanelState and Shared UI Components

**Files:**
- Create: `Navigator/Navigator/Panel/PanelState.swift`
- Create: `Navigator/Navigator/Views/ControlButton.swift`
- Create: `Navigator/Navigator/Views/StatusDot.swift`

- [ ] **Step 1: Create directories**

```bash
cd ~/Code/Personal/Navigator
mkdir -p Navigator/Panel Navigator/Settings
```

- [ ] **Step 2: Write PanelState.swift**

```swift
import Foundation

/// The three visual states of the floating panel.
enum PanelState: Equatable {
    case pill
    case expanded
    case expandedWithTranscript
}
```

- [ ] **Step 3: Write ControlButton.swift**

A reusable circular button used in the expanded controls row.

```swift
import SwiftUI

/// A circular control button with an SF Symbol icon.
struct ControlButton: View {
    let systemName: String
    let isActive: Bool
    var activeColor: Color = .green
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isActive ? activeColor : .white.opacity(0.7))
                .frame(width: 36, height: 36)
                .background(
                    Circle()
                        .fill(isActive ? activeColor.opacity(0.15) : .white.opacity(0.08))
                )
                .overlay(
                    Circle()
                        .strokeBorder(
                            isActive ? activeColor.opacity(0.3) : .clear,
                            lineWidth: 1
                        )
                )
        }
        .buttonStyle(.plain)
    }
}
```

- [ ] **Step 4: Write StatusDot.swift**

```swift
import SwiftUI

/// Animated status dot that changes color based on session state.
struct StatusDot: View {
    let state: AppCoordinator.SessionState

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .shadow(color: color.opacity(0.6), radius: 4)
    }

    private var color: Color {
        switch state {
        case .disconnected: return .gray
        case .connecting: return .yellow
        case .connected: return .green
        case .error: return .red
        }
    }
}
```

- [ ] **Step 5: Build**

```bash
cd ~/Code/Personal/Navigator
xcodebuild -scheme Navigator -destination 'platform=macOS' build
```

Expected: Build succeeds.

- [ ] **Step 6: Commit**

```bash
cd ~/Code/Personal/Navigator
git add Navigator/Panel/PanelState.swift Navigator/Views/ControlButton.swift Navigator/Views/StatusDot.swift
git commit -m "feat: add PanelState enum and shared UI components"
```

---

## Task 2: Add panelState to AppCoordinator

**Files:**
- Modify: `Navigator/Navigator/AppCoordinator.swift`

- [ ] **Step 1: Add panelState and transcript toggle to AppCoordinator**

Add these properties near the top of the class, after the `audioLevel` property:

```swift
    var panelState: PanelState = .pill
    var isTranscriptVisible: Bool = false
```

- [ ] **Step 2: Add methods to toggle panel state**

Add these methods after the `toggleMute()` method:

```swift
    /// Expand from pill to expanded view.
    func expandPanel() {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            panelState = isTranscriptVisible ? .expandedWithTranscript : .expanded
        }
    }

    /// Collapse from expanded back to pill.
    func collapsePanel() {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            panelState = .pill
        }
    }

    /// Toggle the transcript visibility.
    func toggleTranscript() {
        isTranscriptVisible.toggle()
        if panelState != .pill {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                panelState = isTranscriptVisible ? .expandedWithTranscript : .expanded
            }
        }
    }
```

- [ ] **Step 3: Build**

```bash
cd ~/Code/Personal/Navigator
xcodebuild -scheme Navigator -destination 'platform=macOS' build
```

Expected: Build succeeds.

- [ ] **Step 4: Commit**

```bash
cd ~/Code/Personal/Navigator
git add Navigator/AppCoordinator.swift
git commit -m "feat: add panelState and transcript toggle to AppCoordinator"
```

---

## Task 3: Create ExpandedView

**Files:**
- Create: `Navigator/Navigator/Panel/ExpandedView.swift`

- [ ] **Step 1: Write ExpandedView**

This is the expanded panel — header, dark box with waveform (+ optional transcript), and controls row.

```swift
import SwiftUI

/// The expanded floating panel view with waveform, optional transcript, and controls.
struct ExpandedView: View {
    @Bindable var coordinator: AppCoordinator

    var body: some View {
        VStack(spacing: 12) {
            // Header
            header

            // Dark box — waveform (+ transcript when toggled)
            darkBox

            // Controls row
            controlsRow
        }
        .padding(16)
        .frame(width: coordinator.panelState == .expandedWithTranscript ? 300 : 280)
    }

    // MARK: - Header

    private var header: some View {
        HStack {
            HStack(spacing: 8) {
                StatusDot(state: coordinator.sessionState)
                Text(statusLabel)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(statusLabelColor)
            }

            Spacer()

            Text("Navi")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))

            Spacer()

            // Collapse chevron
            Button(action: { coordinator.collapsePanel() }) {
                Image(systemName: "chevron.up")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.4))
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Dark Box (Waveform + Transcript)

    private var darkBox: some View {
        VStack(spacing: 0) {
            // Waveform — always present
            WaveformView(
                isActive: coordinator.sessionState == .connected,
                barCount: 24
            )
            .frame(height: coordinator.panelState == .expandedWithTranscript ? 28 : 36)
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, coordinator.panelState == .expandedWithTranscript ? 0 : 12)

            // Separator + Transcript (when visible)
            if coordinator.panelState == .expandedWithTranscript {
                Divider()
                    .background(.white.opacity(0.06))
                    .padding(.horizontal, 8)
                    .padding(.top, 8)

                TranscriptView(transcript: coordinator.transcript)
                    .frame(maxHeight: 150)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(.black.opacity(0.3))
        )
    }

    // MARK: - Controls Row

    private var controlsRow: some View {
        HStack {
            HStack(spacing: 10) {
                // Mic
                ControlButton(
                    systemName: coordinator.audioCapture.isCapturing ? "mic.fill" : "mic.slash.fill",
                    isActive: coordinator.audioCapture.isCapturing,
                    activeColor: .white,
                    action: { coordinator.toggleMute() }
                )

                // Screen share (placeholder — Phase 3)
                ControlButton(
                    systemName: "display",
                    isActive: false,
                    activeColor: .green,
                    action: { /* Phase 3 */ }
                )

                // Transcript toggle
                ControlButton(
                    systemName: "text.bubble",
                    isActive: coordinator.isTranscriptVisible,
                    activeColor: .blue,
                    action: { coordinator.toggleTranscript() }
                )
            }

            Spacer()

            // Stop
            ControlButton(
                systemName: "stop.fill",
                isActive: true,
                activeColor: .red,
                action: {
                    Task { await coordinator.stopSession() }
                }
            )
        }
    }

    // MARK: - Helpers

    private var statusLabel: String {
        switch coordinator.sessionState {
        case .disconnected: return "Disconnected"
        case .connecting: return "Connecting..."
        case .connected: return "Listening"
        case .error: return "Error"
        }
    }

    private var statusLabelColor: Color {
        switch coordinator.sessionState {
        case .disconnected: return .gray
        case .connecting: return .yellow
        case .connected: return .green
        case .error: return .red
        }
    }
}
```

- [ ] **Step 2: Build**

```bash
cd ~/Code/Personal/Navigator
xcodebuild -scheme Navigator -destination 'platform=macOS' build
```

Expected: Build succeeds (TranscriptView not yet created — will fail). Create it next.

---

## Task 4: Create TranscriptView

**Files:**
- Create: `Navigator/Navigator/Panel/TranscriptView.swift`

- [ ] **Step 1: Write TranscriptView**

```swift
import SwiftUI

/// Scrolling conversation transcript showing timestamped messages.
struct TranscriptView: View {
    let transcript: [(speaker: String, text: String, time: Date)]

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "h:mm a"
        return f
    }()

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(transcript.enumerated()), id: \.offset) { index, entry in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(entry.speaker)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(entry.speaker == "Navi" ? .blue.opacity(0.6) : .white.opacity(0.4))

                                Text(Self.timeFormatter.string(from: entry.time))
                                    .font(.system(size: 9))
                                    .foregroundStyle(.white.opacity(0.2))
                            }

                            Text(entry.text)
                                .font(.system(size: 12))
                                .foregroundStyle(entry.speaker == "Navi" ? .blue.opacity(0.85) : .white.opacity(0.8))
                                .lineSpacing(2)
                                .textSelection(.enabled)
                        }
                        .id(index)
                    }
                }
            }
            .onChange(of: transcript.count) { _, _ in
                // Auto-scroll to latest message
                if let last = transcript.indices.last {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(last, anchor: .bottom)
                    }
                }
            }
        }
    }
}
```

- [ ] **Step 2: Build**

```bash
cd ~/Code/Personal/Navigator
xcodebuild -scheme Navigator -destination 'platform=macOS' build
```

Expected: Build succeeds now that both ExpandedView and TranscriptView exist.

- [ ] **Step 3: Commit**

```bash
cd ~/Code/Personal/Navigator
git add Navigator/Panel/ExpandedView.swift Navigator/Panel/TranscriptView.swift
git commit -m "feat: add ExpandedView and TranscriptView for panel states"
```

---

## Task 5: Create FloatingPanelController (NSPanel)

**Files:**
- Create: `Navigator/Navigator/Panel/FloatingPanelController.swift`

- [ ] **Step 1: Write FloatingPanelController**

This is the NSPanel subclass that provides the native floating window behavior with vibrancy.

```swift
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
```

- [ ] **Step 2: Write PanelContentView**

This is the SwiftUI view that switches between pill and expanded states, hosted inside the NSPanel.

Add to the bottom of `FloatingPanelController.swift` (or create as a separate file — keeping it together since it's tightly coupled):

```swift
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
```

- [ ] **Step 3: Build**

```bash
cd ~/Code/Personal/Navigator
xcodebuild -scheme Navigator -destination 'platform=macOS' build
```

Expected: Build succeeds.

- [ ] **Step 4: Commit**

```bash
cd ~/Code/Personal/Navigator
git add Navigator/Panel/FloatingPanelController.swift
git commit -m "feat: add FloatingPanelController with NSPanel, vibrancy, and state switching"
```

---

## Task 6: Update PillView for Panel Integration

**Files:**
- Modify: `Navigator/Navigator/Views/PillView.swift`

- [ ] **Step 1: Update PillView**

Replace the entire contents of `PillView.swift`. The pill now uses the shared components and removes its own background (the NSPanel provides vibrancy). Also removes the fixed width — the panel controller manages sizing.

```swift
import SwiftUI

/// The floating pill UI — compact view showing status, waveform, and controls.
/// Tap to expand to the full panel.
struct PillView: View {
    @Bindable var coordinator: AppCoordinator

    var body: some View {
        HStack(spacing: 10) {
            // Status dot
            StatusDot(state: coordinator.sessionState)

            // Waveform
            WaveformView(isActive: coordinator.sessionState == .connected, barCount: 20)
                .frame(height: 20)

            // Controls
            HStack(spacing: 6) {
                // Mic toggle
                Button(action: { coordinator.toggleMute() }) {
                    Image(systemName: coordinator.audioCapture.isCapturing ? "mic.fill" : "mic.slash.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.7))
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(.white.opacity(0.1)))
                }
                .buttonStyle(.plain)

                // Stop / Start
                Button(action: {
                    Task {
                        if coordinator.sessionState == .connected {
                            await coordinator.stopSession()
                        } else {
                            await coordinator.startSession()
                        }
                    }
                }) {
                    Image(systemName: coordinator.sessionState == .connected ? "stop.fill" : "play.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(coordinator.sessionState == .connected ? .red : .green)
                        .frame(width: 24, height: 24)
                        .background(
                            Circle().fill(
                                coordinator.sessionState == .connected
                                    ? Color.red.opacity(0.15)
                                    : Color.green.opacity(0.15)
                            )
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(width: 240)
    }
}
```

- [ ] **Step 2: Build**

```bash
cd ~/Code/Personal/Navigator
xcodebuild -scheme Navigator -destination 'platform=macOS' build
```

- [ ] **Step 3: Commit**

```bash
cd ~/Code/Personal/Navigator
git add Navigator/Views/PillView.swift
git commit -m "refactor: update PillView for NSPanel integration"
```

---

## Task 7: Update NavigatorApp to Use FloatingPanelController

**Files:**
- Modify: `Navigator/Navigator/NavigatorApp.swift`

- [ ] **Step 1: Replace NavigatorApp.swift**

Replace the entire contents. This removes the SwiftUI `Window` scene and spawns the NSPanel on launch instead.

```swift
import SwiftUI

@main
struct NavigatorApp: App {

    @State private var coordinator = AppCoordinator()
    @State private var panelController: FloatingPanelController?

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

                    Button(coordinator.audioCapture.isCapturing ? "Mute Mic" : "Unmute Mic") {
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

                Button("Settings...") {
                    // Phase 2 Task 8 will implement this
                    NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                }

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
```

> **Note:** This references `SettingsView` which is built in Task 8. The app will not compile until Task 8 is complete. If you need an intermediate build, temporarily comment out the `Settings` scene.

- [ ] **Step 2: Add NSApp delegate setup for showing panel on launch**

The panel should auto-show on launch. Add an `init()` to NavigatorApp or use `.onAppear` — but since `MenuBarExtra` doesn't support `.onAppear`, we use a slight delay:

Add this modifier to the `MenuBarExtra`:

```swift
        .menuBarExtraStyle(.window)
        // Show panel on launch
        .onChange(of: coordinator.sessionState) { _, _ in }
```

Actually, the simplest approach: call `showPanel()` from an `NSApplicationDelegateAdaptor` or from the coordinator's init. For now, the "Show Panel" menu item is sufficient. The implementing agent can add auto-show if desired.

- [ ] **Step 3: Commit (after Task 8 completes — builds together)**

---

## Task 8: Create Settings Window

**Files:**
- Create: `Navigator/Navigator/Settings/SettingsView.swift`

- [ ] **Step 1: Write SettingsView**

```swift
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
    @AppStorage("defaultPanelState") private var defaultPanelState = "pill"
    @AppStorage("defaultTranscriptOn") private var defaultTranscriptOn = false

    var body: some View {
        Form {
            Toggle("Launch at login", isOn: $launchAtLogin)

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
```

- [ ] **Step 2: Build and run**

```bash
cd ~/Code/Personal/Navigator
xcodebuild -scheme Navigator -destination 'platform=macOS' build
```

Expected: Build succeeds. The app should show:
- A menubar icon with updated controls
- A floating pill panel with vibrancy
- Click pill → expands with waveform + controls
- Toggle transcript → waveform pins to top, transcript scrolls below
- Chevron or Escape → collapses back to pill
- Settings → tabbed preferences window

- [ ] **Step 3: Commit**

```bash
cd ~/Code/Personal/Navigator
git add Navigator/NavigatorApp.swift Navigator/Settings/SettingsView.swift
git commit -m "feat: add Settings window and update NavigatorApp for NSPanel"
```

---

## Task 9: Panel Position Persistence and Polish

**Files:**
- Modify: `Navigator/Navigator/Panel/FloatingPanelController.swift` (already uses `setFrameAutosaveName`)

- [ ] **Step 1: Verify panel position persistence**

Run the app, drag the pill to a new position, quit, relaunch. The panel should appear in the saved position.

`setFrameAutosaveName("NaviPanel")` in the `FloatingPanelController.init()` handles this automatically.

- [ ] **Step 2: Verify all panel states work**

Manual test checklist:
- [ ] Pill renders with status dot, waveform, mic/stop buttons
- [ ] Click pill → expands with header, dark box waveform, controls row
- [ ] Click transcript toggle → waveform pins to top, transcript area appears below
- [ ] Click chevron → collapses back to pill
- [ ] Press Escape → collapses back to pill
- [ ] Start session → status dot green, waveform animates
- [ ] Stop session → status dot gray, waveform static
- [ ] Panel never steals focus from other windows (type in Terminal while panel is visible)
- [ ] Panel follows Spaces (switch to another Space, panel follows)
- [ ] Panel position persists across restarts

- [ ] **Step 3: Verify settings work**

- [ ] Settings opens from menubar → "Settings..."
- [ ] API tab: can save/clear API key
- [ ] Audio tab: voice picker works
- [ ] Personality tab: system instruction editable, reset to default works

- [ ] **Step 4: Final commit**

```bash
cd ~/Code/Personal/Navigator
git add -A
git commit -m "feat: Phase 2 complete — full UI with NSPanel, pill/expanded/transcript states, settings"
```

---

## Verification Checklist

After completing all tasks, verify:

- [ ] App builds without warnings
- [ ] GeminiLiveClient tests still pass (21 tests)
- [ ] Menubar icon shows with all controls
- [ ] Floating panel appears with vibrancy (translucent dark glass)
- [ ] Pill state: status dot + waveform + mic/stop buttons
- [ ] Expanded state: header + dark box waveform + controls (mic, screen, transcript, stop)
- [ ] Transcript state: waveform pinned top + scrolling transcript in same dark box
- [ ] Transitions are animated (spring) between all states
- [ ] Panel doesn't steal focus from other windows
- [ ] Panel follows Spaces
- [ ] Panel position persists across restarts
- [ ] Settings window opens with 4 tabs
- [ ] Voice conversation still works end-to-end (Phase 1 functionality preserved)
- [ ] Transcript shows conversation in real-time when toggled on
