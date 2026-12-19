# Phase 3: Screen Sharing — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add on-demand screen sharing so the user can say "look at my screen" or press a button, and Navi sees a high-resolution capture of the shared window/display.

**Architecture:** A `ScreenCapture` class wraps ScreenCaptureKit to manage window/display selection and frame capture. Frames are captured at 1 FPS, buffered locally, and sent to Gemini only when triggered (on-demand mode). The existing `SessionManager.sendVideo()` handles the WebSocket send. The system instruction is dynamically updated to reflect screen sharing status.

**Tech Stack:** ScreenCaptureKit (SCShareableContent, SCStream, SCStreamConfiguration, SCContentSharingPicker), CoreGraphics (CGImage → JPEG), SwiftUI.

**Spec reference:** `docs/design/spec.md` — Media Layer > ScreenCapture section and UI Design > Controls.

**Prerequisite:** Phase 2 complete. Full UI with NSPanel, pill/expanded/transcript states, settings. Latest commit: 90cee57.

**Critical learnings from Phases 1-2:**
- Gemini Live API uses **camelCase** JSON — no snake_case CodingKeys
- Native audio models reject `speechConfig.languageCode` and `TranscriptionConfig` fields
- AsyncStream must use `.makeStream()` pattern, not computed properties
- Both stream continuations must call `.finish()` on disconnect
- Handle both `generationComplete` and `turnComplete` events
- Video sessions are limited to **2 minutes** — on-demand mode avoids this by sending frames only when requested (session stays in audio-only 15-minute mode until a frame is sent)

---

## File Structure

### New Files

```
Navigator/Navigator/
├── Screen/
│   └── ScreenCapture.swift           — ScreenCaptureKit wrapper, frame capture, JPEG encoding
```

### Modified Files

```
Navigator/Navigator/
├── AppCoordinator.swift               — Add screen sharing state, trigger logic, system instruction update
├── Panel/ExpandedView.swift           — Enable screen share button, add status indicator
├── Settings/SettingsView.swift        — Add Screen tab (resolution, JPEG quality)
├── NavigatorApp.swift                 — Add screen share toggle to menubar
```

---

## Task 1: Implement ScreenCapture

**Files:**
- Create: `Navigator/Navigator/Screen/ScreenCapture.swift`

- [ ] **Step 1: Create directory**

```bash
cd ~/Code/Personal/Navigator
mkdir -p Navigator/Screen
```

- [ ] **Step 2: Write ScreenCapture.swift**

```swift
import Foundation
import ScreenCaptureKit
import CoreGraphics
import AppKit

/// Manages screen capture via ScreenCaptureKit.
/// Captures frames at 1 FPS from a selected window or display,
/// buffers the latest frame locally, and provides it on demand as JPEG data.
@MainActor
@Observable
final class ScreenCapture: NSObject {

    // MARK: - State

    /// Whether screen capture is currently active.
    private(set) var isCapturing = false

    /// Description of what's being shared (e.g., "Terminal" or "Built-in Display").
    private(set) var shareDescription: String = ""

    /// The latest captured frame as JPEG data, ready to send.
    private(set) var latestFrame: Data?

    // MARK: - Configuration

    /// Capture resolution. Width in pixels — height is calculated from aspect ratio.
    var captureWidth: Int {
        get { UserDefaults.standard.integer(forKey: "captureWidth").clamped(to: 640...3840, default: 1280) }
        set { UserDefaults.standard.set(newValue, forKey: "captureWidth") }
    }

    /// JPEG compression quality (0.0–1.0).
    var jpegQuality: CGFloat {
        get {
            let stored = UserDefaults.standard.double(forKey: "jpegQuality")
            return stored > 0 ? CGFloat(stored) : 0.8
        }
        set { UserDefaults.standard.set(Double(newValue), forKey: "jpegQuality") }
    }

    // MARK: - Private

    private var stream: SCStream?
    private var streamOutput: StreamOutputHandler?
    private var contentFilter: SCContentFilter?

    // MARK: - Public API

    /// Show the native macOS screen/window picker and start capturing.
    func startWithPicker() async throws {
        // Fetch available content
        let content = try await SCShareableContent.excludingDesktopWindows(
            false,
            onScreenWindowsOnly: true
        )

        // Use SCContentSharingPicker for native macOS selection UI
        let picker = SCContentSharingPicker.shared
        picker.isActive = true

        // AIDEV-NOTE: SCContentSharingPicker uses a delegate pattern. We observe its
        // selection via the delegate callback. For a simpler MVP, we can also offer
        // a programmatic fallback that shares the frontmost non-Navigator window.
        // For now, use the programmatic approach since the picker delegate requires
        // more AppKit wiring.

        // Programmatic fallback: share the frontmost non-Navigator window
        if let window = content.windows.first(where: {
            $0.owningApplication?.bundleIdentifier != Bundle.main.bundleIdentifier
                && $0.isOnScreen
                && $0.frame.width > 100
                && $0.frame.height > 100
        }) {
            try await startCapturing(window: window)
        } else if let display = content.displays.first {
            // Fallback to primary display
            try await startCapturing(display: display, excludingApps: content.applications)
        } else {
            throw ScreenCaptureError.noContentAvailable
        }
    }

    /// Start capturing a specific window.
    func startCapturing(window: SCWindow) async throws {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        shareDescription = window.title ?? window.owningApplication?.applicationName ?? "Window"
        try await configureAndStartStream(filter: filter, width: captureWidth)
    }

    /// Start capturing a display, excluding Navigator's own window.
    func startCapturing(display: SCDisplay, excludingApps: [SCRunningApplication]) async throws {
        let excludedApps = excludingApps.filter {
            $0.bundleIdentifier == Bundle.main.bundleIdentifier
        }
        let filter = SCContentFilter(
            display: display,
            excludingApplications: excludedApps,
            exceptingWindows: []
        )
        shareDescription = "Display \(display.displayID)"
        try await configureAndStartStream(filter: filter, width: captureWidth)
    }

    /// Stop capturing.
    func stopCapturing() async {
        do {
            try await stream?.stopCapture()
        } catch {
            print("[ScreenCapture] Error stopping capture: \(error)")
        }
        stream = nil
        streamOutput = nil
        contentFilter = nil
        isCapturing = false
        shareDescription = ""
        latestFrame = nil
    }

    /// Get the latest frame as JPEG data. Returns nil if no frame captured yet.
    func grabFrame() -> Data? {
        return latestFrame
    }

    // MARK: - Private

    private func configureAndStartStream(filter: SCContentFilter, width: Int) async throws {
        let config = SCStreamConfiguration()

        // Calculate height from aspect ratio of the content
        let contentSize = try await SCShareableContent.info(for: filter)
        let aspectRatio = contentSize.contentRect.height / contentSize.contentRect.width
        let height = Int(Double(width) * aspectRatio)

        config.width = width
        config.height = max(height, 1)

        // 1 FPS — we buffer frames locally and send on demand
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)

        // Don't capture audio via screen capture (we have our own mic pipeline)
        config.capturesAudio = false
        config.showsCursor = true

        // Queue depth of 1 — we only need the latest frame
        config.queueDepth = 1

        let outputHandler = StreamOutputHandler { [weak self] jpegData in
            Task { @MainActor in
                self?.latestFrame = jpegData
            }
        }
        self.streamOutput = outputHandler
        self.contentFilter = filter

        let captureStream = SCStream(filter: filter, configuration: config, delegate: nil)
        try captureStream.addStreamOutput(outputHandler, type: .screen, sampleHandlerQueue: .global(qos: .userInteractive))
        try await captureStream.startCapture()

        self.stream = captureStream
        self.isCapturing = true

        print("[ScreenCapture] Started capturing: \(shareDescription) at \(width)x\(config.height)")
    }
}

// MARK: - Stream Output Handler

/// Receives CMSampleBuffers from ScreenCaptureKit and converts to JPEG.
private class StreamOutputHandler: NSObject, SCStreamOutput {

    private let jpegQuality: CGFloat
    private let onFrame: (Data) -> Void

    init(jpegQuality: CGFloat = 0.8, onFrame: @escaping (Data) -> Void) {
        self.jpegQuality = UserDefaults.standard.double(forKey: "jpegQuality") > 0
            ? CGFloat(UserDefaults.standard.double(forKey: "jpegQuality"))
            : 0.8
        self.onFrame = onFrame
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen else { return }
        guard let imageBuffer = sampleBuffer.imageBuffer else { return }

        let ciImage = CIImage(cvImageBuffer: imageBuffer)
        let context = CIContext()
        guard let cgImage = context.createCGImage(ciImage, from: ciImage.extent) else { return }

        // Convert CGImage to JPEG Data
        let bitmapRep = NSBitmapImageRep(cgImage: cgImage)
        guard let jpegData = bitmapRep.representation(
            using: .jpeg,
            properties: [.compressionFactor: jpegQuality]
        ) else { return }

        onFrame(jpegData)
    }
}

// MARK: - Error

enum ScreenCaptureError: LocalizedError {
    case noContentAvailable

    var errorDescription: String? {
        switch self {
        case .noContentAvailable:
            return "No windows or displays available to capture"
        }
    }
}

// MARK: - Int Extension

private extension Int {
    func clamped(to range: ClosedRange<Int>, default defaultValue: Int) -> Int {
        if self == 0 { return defaultValue }
        return min(max(self, range.lowerBound), range.upperBound)
    }
}
```

> **Implementation note:** `SCShareableContent.info(for:)` may not exist in all macOS SDK versions. If it doesn't compile, calculate the aspect ratio from the `SCWindow.frame` or `SCDisplay.width/height` properties directly instead of using `contentRect`.

- [ ] **Step 3: Add Screen Recording permission to Info.plist**

The implementing agent must add the `NSScreenCaptureUsageDescription` key to the app's Info.plist (or in Xcode's target settings under "Privacy - Screen Capture Usage Description"):

```
Privacy - Screen Capture Usage Description: Navigator needs screen access to share your screen with the AI assistant.
```

- [ ] **Step 4: Build**

```bash
cd ~/Code/Personal/Navigator
xcodebuild -scheme Navigator -destination 'platform=macOS' build
```

Expected: Build succeeds. Screen recording permission will be requested at runtime on first use.

- [ ] **Step 5: Commit**

```bash
cd ~/Code/Personal/Navigator
git add Navigator/Screen/ScreenCapture.swift
git commit -m "feat: add ScreenCapture with ScreenCaptureKit for on-demand frame capture"
```

---

## Task 2: Add Screen Sharing State to AppCoordinator

**Files:**
- Modify: `Navigator/Navigator/AppCoordinator.swift`

- [ ] **Step 1: Add ScreenCapture property**

Near the other component declarations (after `audioPlayback`), add:

```swift
    let screenCapture = ScreenCapture()
```

- [ ] **Step 2: Add screen sharing methods**

Add these methods after the `toggleTranscript()` method:

```swift
    // MARK: - Screen Sharing

    /// Start screen sharing — shows the window/display picker.
    func startScreenShare() async {
        do {
            try await screenCapture.startWithPicker()
            print("[Navi] Screen sharing started: \(screenCapture.shareDescription)")
        } catch {
            print("[Navi] Screen share error: \(error)")
        }
    }

    /// Stop screen sharing.
    func stopScreenShare() async {
        await screenCapture.stopCapturing()
        print("[Navi] Screen sharing stopped")
    }

    /// Toggle screen sharing on/off.
    func toggleScreenShare() async {
        if screenCapture.isCapturing {
            await stopScreenShare()
        } else {
            await startScreenShare()
        }
    }

    /// Send the latest screen frame to Gemini (on-demand).
    /// Called when the user says "look at my screen" or presses the screen share send button.
    func sendScreenFrame() async {
        guard let frame = screenCapture.grabFrame() else {
            print("[Navi] No screen frame available to send")
            return
        }
        guard let manager = sessionManager else {
            print("[Navi] No active session — cannot send frame")
            return
        }

        do {
            try await manager.sendVideo(frame)
            let sizeKB = frame.count / 1024
            print("[Navi] Sent screen frame: \(sizeKB)KB JPEG")
        } catch {
            print("[Navi] Error sending screen frame: \(error)")
        }
    }
```

- [ ] **Step 3: Update system instruction to reflect screen sharing status**

In the `startSession()` method, after the line that builds `systemInstruction` (line ~149), update the screen-awareness claim dynamically. Replace the fixed "You cannot see the user's screen." in `defaultSystemInstruction` with dynamic injection.

Change `defaultSystemInstruction` to:

```swift
    // AIDEV-NOTE: Screen awareness claim is injected dynamically in startSession()
    // based on whether screen sharing is active. Do NOT add static screen claims here.
    let defaultSystemInstruction = """
    A pair programming companion. You can hear the user via audio. \
    Keep responses concise and spoken — you're having a conversation, not writing \
    documentation. Be direct when you spot issues. Assume the user is a senior \
    engineer. Be friendly and helpful like a good colleague sitting next to them.
    """
```

Then in `startSession()`, after building the `timeContext` string and before assembling `systemInstruction`, add:

```swift
        let screenContext: String
        if screenCapture.isCapturing {
            screenContext = "You can see the user's screen (shared via \(screenCapture.shareDescription)). When they ask you to look at their screen, reference specific code, line numbers, and UI elements you can see. "
        } else {
            screenContext = "You cannot see the user's screen. "
        }
```

Then update the final `systemInstruction` assembly to include `screenContext`:

```swift
        let systemInstruction = "You are \(assistantName). \(languageHint)\(timeContext)\(screenContext)\(baseInstruction)"
```

- [ ] **Step 4: Add keyword detection for "look at my screen"**

In the `handleEvent` method, in the `.inputTranscription` case, add keyword detection to auto-send a frame:

```swift
        case .inputTranscription(let text):
            print("[Navi] You: \(text)")
            appendTranscript(speaker: "You", text: text)

            // Auto-send screen frame when user asks Navi to look
            if screenCapture.isCapturing {
                let lower = text.lowercased()
                if lower.contains("look at") || lower.contains("see my screen")
                    || lower.contains("check my screen") || lower.contains("what's on my screen")
                    || lower.contains("can you see") {
                    await sendScreenFrame()
                }
            }
```

- [ ] **Step 5: Clean up screen capture on session stop**

In `stopSession()`, after `audioPlayback.stop()`, add:

```swift
        await screenCapture.stopCapturing()
```

- [ ] **Step 6: Build**

```bash
cd ~/Code/Personal/Navigator
xcodebuild -scheme Navigator -destination 'platform=macOS' build
```

- [ ] **Step 7: Commit**

```bash
cd ~/Code/Personal/Navigator
git add Navigator/AppCoordinator.swift
git commit -m "feat: add screen sharing state and on-demand frame sending to AppCoordinator"
```

---

## Task 3: Enable Screen Share Button in ExpandedView

**Files:**
- Modify: `Navigator/Navigator/Panel/ExpandedView.swift`

- [ ] **Step 1: Update the screen share button**

In the controls row, replace the disabled screen share placeholder (lines 96-103) with:

```swift
                // Screen share
                ControlButton(
                    systemName: coordinator.screenCapture.isCapturing ? "display.badge.checkmark" : "display",
                    isActive: coordinator.screenCapture.isCapturing,
                    activeColor: .green,
                    tooltip: coordinator.screenCapture.isCapturing
                        ? "Stop sharing: \(coordinator.screenCapture.shareDescription)"
                        : "Share screen",
                    action: {
                        Task { await coordinator.toggleScreenShare() }
                    }
                )
```

- [ ] **Step 2: Add share description to header (optional)**

In the header section, after the status label, add a screen share indicator when active. After the `HStack` containing `StatusDot` and status label:

```swift
            if coordinator.screenCapture.isCapturing {
                HStack(spacing: 4) {
                    Image(systemName: "display")
                        .font(.system(size: 9))
                        .foregroundStyle(.green.opacity(0.7))
                    Text(coordinator.screenCapture.shareDescription)
                        .font(.system(size: 9))
                        .foregroundStyle(.green.opacity(0.5))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
```

- [ ] **Step 3: Build**

```bash
cd ~/Code/Personal/Navigator
xcodebuild -scheme Navigator -destination 'platform=macOS' build
```

- [ ] **Step 4: Commit**

```bash
cd ~/Code/Personal/Navigator
git add Navigator/Panel/ExpandedView.swift
git commit -m "feat: enable screen share button and status indicator in ExpandedView"
```

---

## Task 4: Add Screen Tab to Settings

**Files:**
- Modify: `Navigator/Navigator/Settings/SettingsView.swift`

- [ ] **Step 1: Add Screen tab to SettingsView**

In the `TabView` body, after the `AudioTab` tab item, add:

```swift
            ScreenTab()
                .tabItem { Label("Screen", systemImage: "display") }
```

- [ ] **Step 2: Write ScreenTab**

Add at the bottom of `SettingsView.swift`:

```swift
// MARK: - Screen Tab

struct ScreenTab: View {
    @AppStorage("captureWidth") private var captureWidth = 1280
    @AppStorage("jpegQuality") private var jpegQuality = 0.8

    private let resolutionPresets: [(label: String, width: Int)] = [
        ("640×480 (Low)", 640),
        ("1280×720 (HD)", 1280),
        ("1920×1080 (Full HD)", 1920),
    ]

    var body: some View {
        Form {
            Section("Capture Resolution") {
                Picker("Resolution", selection: $captureWidth) {
                    ForEach(resolutionPresets, id: \.width) { preset in
                        Text(preset.label).tag(preset.width)
                    }
                }

                Text("Higher resolution captures more detail but uses more bandwidth and tokens.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("JPEG Quality") {
                HStack {
                    Slider(value: $jpegQuality, in: 0.3...1.0, step: 0.1)
                    Text("\(Int(jpegQuality * 100))%")
                        .font(.caption)
                        .frame(width: 35, alignment: .trailing)
                }

                Text("Lower quality reduces file size. 80% is a good balance for code readability.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Mode") {
                Text("On-demand: Frames are captured continuously but only sent to the AI when you ask (e.g., \"look at my screen\") or press the share button.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Text("Continuous mode (auto-send every frame) is planned for a future update when API session limits are relaxed.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .formStyle(.grouped)
    }
}
```

- [ ] **Step 3: Build**

```bash
cd ~/Code/Personal/Navigator
xcodebuild -scheme Navigator -destination 'platform=macOS' build
```

- [ ] **Step 4: Commit**

```bash
cd ~/Code/Personal/Navigator
git add Navigator/Settings/SettingsView.swift
git commit -m "feat: add Screen settings tab with resolution and JPEG quality controls"
```

---

## Task 5: Add Screen Share Toggle to Menubar

**Files:**
- Modify: `Navigator/Navigator/NavigatorApp.swift`

- [ ] **Step 1: Add screen share controls to menubar dropdown**

In `NavigatorApp.swift`, inside the `if coordinator.authProvider.isAuthenticated` block, after the "Mute Mic" / "Unmute Mic" button, add:

```swift
                    if coordinator.screenCapture.isCapturing {
                        Button("Stop Sharing (\(coordinator.screenCapture.shareDescription))") {
                            Task { await coordinator.stopScreenShare() }
                        }
                    } else {
                        Button("Share Screen...") {
                            Task { await coordinator.startScreenShare() }
                        }
                        .disabled(coordinator.sessionState != .connected)
                    }
```

- [ ] **Step 2: Build and run**

```bash
cd ~/Code/Personal/Navigator
xcodebuild -scheme Navigator -destination 'platform=macOS' build
```

- [ ] **Step 3: Commit**

```bash
cd ~/Code/Personal/Navigator
git add Navigator/NavigatorApp.swift
git commit -m "feat: add screen share toggle to menubar"
```

---

## Task 6: Integration Test — Screen Sharing

Manual integration test to verify the full screen sharing pipeline.

- [ ] **Step 1: Start a session**

Run the app, start a voice session.

- [ ] **Step 2: Start screen sharing**

Click the screen share button in the expanded panel (or menubar → "Share Screen..."). The button should highlight green and show the shared window name.

Expected: Screen recording permission prompt on first use. After granting, the screen share button turns green with the window name in the header.

- [ ] **Step 3: Ask Navi to look at your screen**

Say: "Hey Navi, can you look at what's on my screen?"

Expected: The app detects the keyword, sends the latest JPEG frame to Gemini. Navi responds describing what she sees. Check the Xcode console for `[Navi] Sent screen frame: XXkB JPEG`.

- [ ] **Step 4: Verify resolution settings**

Open Settings → Screen. Change resolution to 640×480. Ask Navi to look again. Change to 1920×1080. Ask again. Verify the console shows different JPEG sizes.

- [ ] **Step 5: Stop screen sharing**

Click the screen share button again (or menubar → "Stop Sharing"). The button should return to its inactive state.

- [ ] **Step 6: Verify session timer behavior**

After sending a video frame, check if `SessionManager.isVideoActive` flipped to true and the session timer switched to the 2-minute limit. Note: in on-demand mode, this only happens when a frame is actually sent, not when capture starts.

- [ ] **Step 7: Debug if needed**

Common issues:
- **"No windows or displays available"**: App needs Screen Recording permission. Check System Settings → Privacy & Security → Screen Recording.
- **`SCShareableContent.info(for:)` doesn't compile**: Replace with manual aspect ratio calculation from `SCWindow.frame` or `SCDisplay.width/height`.
- **Black/empty frames**: Some windows (e.g., DRM-protected content) produce empty captures. Try a different window.
- **Very large JPEG files**: Reduce resolution or JPEG quality in settings.

- [ ] **Step 8: Final commit**

```bash
cd ~/Code/Personal/Navigator
git add -A
git commit -m "feat: Phase 3 complete — on-demand screen sharing with ScreenCaptureKit"
```

---

## Verification Checklist

After completing all tasks, verify:

- [ ] App builds without warnings
- [ ] All existing tests still pass (21+ tests)
- [ ] Screen share button in expanded panel works (starts/stops capture)
- [ ] Screen share button highlights green when active, shows window name
- [ ] Menubar shows screen share toggle
- [ ] Settings → Screen tab shows resolution and quality controls
- [ ] Saying "look at my screen" triggers frame send (check console)
- [ ] Navi describes what she sees on screen after frame send
- [ ] Screen recording permission prompt appears on first use
- [ ] Stopping screen share clears the status indicator
- [ ] Stopping the session also stops screen sharing
- [ ] JPEG size varies with resolution/quality settings
- [ ] Voice conversation still works when screen sharing is active
- [ ] Voice conversation still works when screen sharing is NOT active
