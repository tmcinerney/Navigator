import AVFAudio
import Foundation
import GeminiLiveClient
import SwiftUI

/// Central state coordinator for the Navigator app.
/// Owns the session, audio pipeline, transcript, and connection state.
/// All UI observes this single source of truth.
// AIDEV-NOTE: @MainActor is required so that all state mutations (transcript, sessionState, etc.)
// happen on the main thread. Without it, the event processing Task runs on the cooperative pool
// and SwiftUI never observes the changes.
@MainActor
@Observable
final class AppCoordinator {

    // MARK: - State

    enum SessionState: Equatable {
        case disconnected
        case connecting
        case connected
        case error(String)
    }

    private(set) var sessionState: SessionState = .disconnected
    private(set) var transcript: [TranscriptEntry] = []
    private(set) var audioLevel: Float = 0.0
    var panelState: PanelState = .pill
    var isTranscriptVisible: Bool = false

    // AIDEV-NOTE: isMuted controls whether mic audio is sent to Gemini. The audio
    // engine keeps running so the AsyncStream stays alive and the send loop doesn't
    // terminate. Previous approach (stopping AudioCapture) killed the stream and the
    // send loop never recovered on unmute.
    private(set) var isMuted = false

    // AIDEV-NOTE: Suppresses mic audio sending while Navi is speaking to prevent
    // echo-triggered barge-in. Without AEC (which requires a single AVAudioEngine
    // for both capture and playback), the mic picks up Navi's speaker output and
    // Gemini interprets it as user speech, cutting off responses mid-sentence.
    private var isNaviSpeaking = false

    // MARK: - Components

    let authProvider = AuthProvider()
    let audioCapture = AudioCapture()
    let audioPlayback = AudioPlayback()
    let screenCapture = ScreenCapture()
    private var sessionManager: SessionManager?
    // AIDEV-NOTE: Single shared AVAudioEngine for both capture and playback.
    // Two separate engines conflict on the same hardware, causing -10877 errors.
    private var sharedAudioEngine: AVAudioEngine?

    // MARK: - Tasks

    private var audioSendTask: Task<Void, Never>?
    private var eventProcessTask: Task<Void, Never>?

    // AIDEV-NOTE: Auto-retry for transient Gemini connection failures. The server
    // sometimes closes the WebSocket immediately after setupComplete (possibly rate
    // limiting on rapid reconnections). We retry up to 2 times with a 1s delay.
    private var sessionConnectedAt: Date?
    private var autoRetryCount = 0
    private let maxAutoRetries = 2

    // MARK: - Configuration

    /// The assistant's display name, configurable in Settings > Personality.
    var assistantName: String {
        UserDefaults.standard.string(forKey: "assistantName") ?? "Navi"
    }

    /// Resolved transcription language — user override or system default.
    var transcriptionLanguage: String {
        let override = UserDefaults.standard.string(forKey: "transcriptionLanguage") ?? ""
        if override.isEmpty {
            // Extract two-letter language code from system preferred language (e.g. "en-US" → "en")
            let preferred = Locale.preferredLanguages.first ?? "en"
            return String(preferred.prefix(2))
        }
        return override
    }

    // AIDEV-NOTE: Screen awareness claim is injected dynamically in startSession()
    // based on whether screen sharing is active. Do NOT add static screen claims here.
    let defaultSystemInstruction = """
    A pair programming companion. You can hear the user via audio. \
    Keep responses concise and spoken — you're having a conversation, not writing \
    documentation. Be direct when you spot issues. Assume the user is a senior \
    engineer. Be friendly and helpful like a good colleague sitting next to them.
    """

    // MARK: - Session Lifecycle

    /// Start a voice session with Gemini.
    func startSession() async {
        // Guard against starting while already connected or mid-connect
        if case .connected = sessionState {
            print("[Navi] Ignoring startSession — already connected")
            return
        }
        if case .connecting = sessionState {
            print("[Navi] Ignoring startSession — already connecting")
            return
        }

        guard let apiKey = authProvider.apiKey, !apiKey.isEmpty else {
            print("[Navi] ERROR: No API key configured")
            sessionState = .error("No API key configured")
            return
        }

        // If there's an existing session (e.g. error state), clean it up first
        if sessionManager != nil {
            await stopSession()
        }

        print("[Navi] Starting session...")
        sessionState = .connecting
        transcript = []
        isMuted = false

        let manager = SessionManager()
        self.sessionManager = manager

        // Read settings from UserDefaults (@AppStorage writes here)
        let voiceName = UserDefaults.standard.string(forKey: "selectedVoice") ?? "Puck"
        let customInstruction = UserDefaults.standard.string(forKey: "systemInstruction")
        let baseInstruction = (customInstruction?.isEmpty ?? true)
            ? defaultSystemInstruction
            : customInstruction!
        // AIDEV-NOTE: Identity prefix and language hint are always prepended.
        // Native audio models don't support speechConfig.languageCode, so language
        // must be controlled via system instructions (per Google's recommendation).
        let language = transcriptionLanguage
        // AIDEV-NOTE: Both input and output language hints are needed. Native audio models
        // do ASR language detection server-side and can't be controlled via API fields.
        // System instructions are our only lever for language context.
        let langName = languageDisplayName(for: language)
        let languageHint = "The user speaks \(langName). ALWAYS respond in \(langName). "
        // AIDEV-NOTE: Inject current time at session start so the model has a reference point.
        // The model has no real clock — without this it hallucinates wildly wrong times.
        let now = Date()
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm a"
        formatter.timeZone = .current
        let timeString = formatter.string(from: now) // e.g. "6:10 PM"
        let timezone = TimeZone.current.identifier    // e.g. "America/Los_Angeles"
        let timeContext = "The current time is \(timeString) (\(timezone)). "
        let screenContext: String
        if screenCapture.isCapturing {
            screenContext = "You can see the user's screen (shared via \(screenCapture.shareDescription)). When they ask you to look at their screen, reference specific code, line numbers, and UI elements you can see. "
        } else {
            screenContext = "You cannot see the user's screen. "
        }
        let systemInstruction = "You are \(assistantName). \(languageHint)\(timeContext)\(screenContext)\(baseInstruction)"

        do {
            print("[Navi] Connecting to Gemini Live API (voice: \(voiceName), lang: \(language))...")
            try await manager.start(
                apiKey: apiKey,
                voiceName: voiceName,
                systemInstruction: systemInstruction
            )
            print("[Navi] WebSocket connected, setup message sent")

            // AIDEV-NOTE: Single shared AVAudioEngine for both capture and playback.
            // Using two separate engines caused hardware conflicts (-10877, HALC errors)
            // because they fought over the same hardware I/O context.
            let engine = AVAudioEngine()
            self.sharedAudioEngine = engine

            // Configure playback first (attaches player node)
            print("[Navi] Configuring audio playback...")
            audioPlayback.start(engine: engine)

            // Configure capture (installs input tap, creates converter)
            print("[Navi] Configuring audio capture...")
            try audioCapture.start(engine: engine)

            // Start the single engine — drives both capture and playback
            print("[Navi] Starting shared audio engine...")
            try engine.start()
            audioPlayback.play()
            print("[Navi] Audio engine running (capture + playback)")

            sessionState = .connected
            sessionConnectedAt = Date()
            autoRetryCount = 0
            print("[Navi] Session fully connected")

            // Start sending mic audio to Gemini
            startAudioSendLoop(manager: manager)

            // Start processing events from Gemini
            startEventProcessing(manager: manager)

        } catch {
            print("[Navi] ERROR: Session start failed: \(error)")
            sessionState = .error(error.localizedDescription)
        }
    }

    /// Stop the current session.
    func stopSession() async {
        audioSendTask?.cancel()
        eventProcessTask?.cancel()
        audioSendTask = nil
        eventProcessTask = nil

        // AIDEV-NOTE: Must reset before next session or send loop permanently suppresses audio
        isNaviSpeaking = false
        isMuted = false

        audioCapture.stop()
        audioPlayback.stop()
        await screenCapture.stopCapturing()
        sharedAudioEngine?.stop()
        sharedAudioEngine = nil
        await sessionManager?.stop()
        sessionManager = nil
        sessionState = .disconnected
    }

    /// Toggle mute on the microphone.
    /// Uses a flag instead of stopping the audio engine so the AsyncStream
    /// stays alive and the send loop doesn't terminate.
    func toggleMute() {
        isMuted.toggle()
    }

    // MARK: - Panel State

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

    // MARK: - Private

    /// Convert a BCP 47 language code to a display name for system instruction injection.
    private func languageDisplayName(for code: String) -> String {
        let locale = Locale(identifier: code)
        return Locale.current.localizedString(forIdentifier: code)?.capitalized
            ?? locale.localizedString(forLanguageCode: code)?.capitalized
            ?? "English"
    }

    /// Append transcription text, consolidating consecutive fragments from the same speaker.
    private func appendTranscript(speaker: String, text: String) {
        if let last = transcript.last, last.speaker == speaker {
            transcript[transcript.count - 1].text += text
        } else {
            transcript.append(TranscriptEntry(speaker: speaker, text: text))
        }
    }

    private func startAudioSendLoop(manager: SessionManager) {
        audioSendTask = Task {
            var sendCount = 0
            var suppressCount = 0
            print("[Navi] Audio send loop started, waiting for chunks...")
            for await chunk in audioCapture.audioChunks {
                guard !Task.isCancelled else { break }

                // Skip sending while muted or while Navi is speaking (echo prevention)
                if isMuted || isNaviSpeaking {
                    suppressCount += 1
                    if suppressCount == 1 || suppressCount % 100 == 0 {
                        let reason = isMuted ? "muted" : "Navi speaking"
                        print("[Navi] Suppressed chunk #\(suppressCount) (\(reason))")
                    }
                    continue
                }
                if suppressCount > 0 {
                    print("[Navi] Mic resumed after suppressing \(suppressCount) chunks")
                    suppressCount = 0
                }

                try? await manager.sendAudio(chunk)
                sendCount += 1
                if sendCount <= 3 || sendCount % 100 == 0 {
                    print("[Navi] Sent audio chunk #\(sendCount): \(chunk.count) bytes")
                }
            }
            print("[Navi] Audio send loop ended")
        }
    }

    private func startEventProcessing(manager: SessionManager) {
        eventProcessTask = Task {
            print("[Navi] Event processing loop started, waiting for events...")
            let events = await manager.events
            for await event in events {
                guard !Task.isCancelled else { break }
                await handleEvent(event)
            }
            print("[Navi] Event processing loop ended")
        }
    }

    private func handleEvent(_ event: GeminiEvent) async {
        switch event {
        case .audioOutput(let data):
            print("[Navi] Received audio output: \(data.count) bytes")
            isNaviSpeaking = true
            audioPlayback.schedule(data)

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

        case .outputTranscription(let text):
            print("[Navi] \(assistantName): \(text)")
            appendTranscript(speaker: assistantName, text: text)

        case .turnComplete:
            print("[Navi] Turn complete")
            isNaviSpeaking = false

        case .interrupted:
            print("[Navi] Barge-in: flushing playback")
            isNaviSpeaking = false
            audioPlayback.flush()

        case .setupComplete:
            print("[Navi] Setup complete — server ready")

        case .goAway(let timeLeft):
            // AIDEV-TODO: Phase 4 will handle session rotation here.
            print("[Navi] GoAway received, time left: \(timeLeft ?? "unknown")")

        case .error(let error):
            // Auto-retry transient disconnects (server closes immediately after setup)
            let isImmediateDisconnect = sessionConnectedAt.map {
                Date().timeIntervalSince($0) < 5
            } ?? false
            if isImmediateDisconnect, autoRetryCount < maxAutoRetries {
                autoRetryCount += 1
                print("[Navi] Transient disconnect (attempt \(autoRetryCount)/\(maxAutoRetries)), retrying in 1s...")
                await stopSession()
                try? await Task.sleep(for: .seconds(1))
                await startSession()
                return
            }

            print("[Navi] Event error: \(error.localizedDescription)")
            sessionState = .error(error.localizedDescription)
            // Clean up so the user can start a fresh session
            await stopSession()
            // Restore the error state (stopSession sets .disconnected)
            sessionState = .error(error.localizedDescription)
        }
    }
}
