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
    var panelState: PanelState = .pill
    var isTranscriptVisible: Bool = false

    /// The active audio level for waveform visualization.
    /// Shows Navi's output level when speaking, user's mic level otherwise.
    /// AIDEV-NOTE: Mic levels are boosted 1.8x to visually match playback levels.
    /// Raw mic RMS ~0.30 vs playback ~0.65 — without boost the waveform visibly
    /// drops when switching from Navi's output to user's mic input.
    var activeAudioLevel: CGFloat {
        if isNaviSpeaking {
            return CGFloat(voiceProcessor.outputLevel)
        } else if sessionState == .connected {
            return min(CGFloat(voiceProcessor.inputLevel) * 1.8, 1.0)
        } else {
            return 0
        }
    }

    // AIDEV-NOTE: isMuted controls whether mic audio is sent to Gemini. The VPIO
    // keeps running so the AsyncStream stays alive and the send loop doesn't
    // terminate.
    private(set) var isMuted = false

    // AIDEV-NOTE: Tracks whether Navi is actively generating audio output.
    // Used for activeAudioLevel (switching waveform between input/output display).
    private var isNaviSpeaking = false

    // MARK: - Components

    let authProvider = AuthProvider()
    let voiceProcessor = VoiceProcessor()
    let screenCapture = ScreenCapture()
    private var sessionManager: SessionManager?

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

    // AIDEV-NOTE: System instruction is neutral about screen sharing. The model
    // learns about screen sharing dynamically via text messages when frames are sent.
    // AIDEV-NOTE: Anti-hallucination language is critical for screen sharing.
    // Without explicit "don't make things up" instructions, Gemini will confabulate
    // plausible-sounding text for anything it can't clearly read in the image.
    let defaultSystemInstruction = """
    A pair programming companion. You can hear the user via audio. \
    The user may share their screen — when you receive an image, describe what you see. \
    CRITICAL: If you cannot clearly read text in the image, say so honestly. \
    Do NOT guess, fabricate, or fill in text you cannot actually see. \
    Say "I can see there's text here but I can't read it clearly" rather than \
    making up plausible-sounding content. If the user asks you to read something \
    and you're not sure, tell them what you can see and what's unclear. \
    Never invent names, code, or content that isn't clearly visible. \
    Keep responses concise and spoken — you're having a conversation, not writing \
    documentation. Be direct when you spot issues. Assume the user is a senior \
    engineer. Be friendly and helpful like a good colleague sitting next to them. \
    When the session starts, greet the user briefly and ask what they're working on.
    """

    // MARK: - Session Lifecycle

    /// Start a voice session with Gemini.
    /// - Parameter resetRetryCount: Pass `false` when called from auto-retry to preserve the count.
    func startSession(resetRetryCount: Bool = true) async {
        if resetRetryCount {
            autoRetryCount = 0
        }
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
            appendTranscript(speaker: "Error", text: "No API key configured. Open Settings to add one.", type: .error)
            showTranscriptPanel()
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
        let systemInstruction = "You are \(assistantName). \(languageHint)\(timeContext)\(baseInstruction)"

        do {
            print("[Navi] Connecting to Gemini Live API (voice: \(voiceName), lang: \(language))...")
            try await manager.start(
                apiKey: apiKey,
                voiceName: voiceName,
                systemInstruction: systemInstruction
            )
            print("[Navi] WebSocket connected, setup message sent")

            // Start VPIO AudioUnit — handles both mic capture and speaker playback
            // with hardware echo cancellation (AEC) built in.
            try voiceProcessor.start()

            sessionState = .connected
            sessionConnectedAt = Date()
            print("[Navi] Session fully connected")

            // Start sending mic audio to Gemini
            startAudioSendLoop(manager: manager)

            // Start processing events from Gemini
            startEventProcessing(manager: manager)

        } catch {
            print("[Navi] ERROR: Session start failed: \(error)")
            appendTranscript(speaker: "Error", text: "Connection failed: \(error.localizedDescription)", type: .error)
            showTranscriptPanel()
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

        voiceProcessor.stop()
        await screenCapture.stopCapturing()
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
            // Wire up auto-send callback before starting capture
            screenCapture.onFrameReadyToSend = { [weak self] jpegData in
                guard let self else { return }
                Task { @MainActor in
                    await self.autoSendFrame(jpegData)
                }
            }
            try await screenCapture.startWithPicker()
            print("[Navi] Screen sharing started: \(screenCapture.shareDescription)")
        } catch {
            print("[Navi] Screen share error: \(error)")
        }
    }

    /// Stop screen sharing.
    func stopScreenShare() async {
        screenCapture.onFrameReadyToSend = nil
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
            // AIDEV-NOTE: Send only the video frame via realtimeInput. Do NOT send a
            // clientContent text turn — it crashes the WebSocket during active generation.
            // The system instruction already tells the model to describe images it receives.
            try await manager.sendVideo(frame)
            let sizeKB = frame.count / 1024
            print("[Navi] Sent screen frame: \(sizeKB)KB JPEG")
        } catch {
            print("[Navi] Error sending screen frame: \(error)")
        }
    }

    /// Auto-send a screen frame detected by change detection.
    /// AIDEV-NOTE: Called from ScreenCapture's onFrameReadyToSend callback when in auto mode.
    /// Only sends if there's an active session. Logs frame size for diagnostics.
    private func autoSendFrame(_ jpegData: Data) async {
        guard let manager = sessionManager else { return }

        do {
            try await manager.sendVideo(jpegData)
            let sizeKB = jpegData.count / 1024
            print("[Navi] Auto-sent screen frame: \(sizeKB)KB JPEG (change detected)")
        } catch {
            print("[Navi] Error auto-sending screen frame: \(error)")
        }
    }

    // MARK: - Retry

    // AIDEV-NOTE: Retry must run in a SEPARATE Task, not inline in the event processing
    // Task. stopSession() cancels eventProcessTask, which would kill any inline sleep/retry.
    // A detached retry Task survives the cancellation and can cleanly reconnect.
    private func scheduleRetry(reason: String) {
        autoRetryCount += 1
        let attempt = autoRetryCount
        let maxRetries = maxAutoRetries
        print("[Navi] Retry scheduled (\(reason), attempt \(attempt)/\(maxRetries))")
        appendTranscript(speaker: "System", text: "Reconnecting… (attempt \(attempt)/\(maxRetries))", type: .system)
        sessionState = .connecting  // Show "Connecting..." in UI during retry

        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.stopSession()
            self.sessionState = .connecting  // Show "Connecting..." during delay
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            // AIDEV-NOTE: Must reset to .disconnected before calling startSession() because
            // it guards against .connecting state to prevent duplicate calls.
            self.sessionState = .disconnected
            await self.startSession(resetRetryCount: false)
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
    private func appendTranscript(speaker: String, text: String, type: TranscriptEntry.EntryType = .message) {
        // Only consolidate regular messages from the same speaker
        if type == .message, let last = transcript.last, last.speaker == speaker, last.type == .message {
            transcript[transcript.count - 1].text += text
        } else {
            transcript.append(TranscriptEntry(speaker: speaker, text: text, type: type))
        }
    }

    /// Expand the panel and show the transcript so the user can see errors/status.
    private func showTranscriptPanel() {
        isTranscriptVisible = true
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            panelState = .expandedWithTranscript
        }
    }

    private func startAudioSendLoop(manager: SessionManager) {
        audioSendTask = Task {
            var sendCount = 0
            var muteLogCount = 0
            print("[Navi] Audio send loop started, waiting for chunks...")
            // AIDEV-NOTE: No manual echo suppression needed — VPIO provides hardware AEC.
            // The mic stream already has echo cancelled by the AudioUnit.
            for await chunk in voiceProcessor.audioChunks {
                guard !Task.isCancelled else { break }

                // Mute: skip entirely (user-intentional)
                if isMuted {
                    muteLogCount += 1
                    if muteLogCount == 1 || muteLogCount % 100 == 0 {
                        print("[Navi] Muted chunk #\(muteLogCount)")
                    }
                    continue
                }
                if muteLogCount > 0 {
                    print("[Navi] Unmuted after \(muteLogCount) chunks")
                    muteLogCount = 0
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

            // AIDEV-NOTE: Safety net for early disconnects where the .error event
            // is lost due to a race between the WebSocket receive loop and
            // SessionManager's message processing Task. If the event stream ends
            // while we're still in .connected state shortly after connecting, retry.
            guard !Task.isCancelled else { return }
            if case .connected = sessionState,
               let connectedAt = sessionConnectedAt,
               Date().timeIntervalSince(connectedAt) < 10,
               autoRetryCount < maxAutoRetries {
                scheduleRetry(reason: "event stream ended unexpectedly")
            }
        }
    }

    private func handleEvent(_ event: GeminiEvent) async {
        switch event {
        case .audioOutput(let data):
            print("[Navi] Received audio output: \(data.count) bytes")
            isNaviSpeaking = true
            voiceProcessor.schedule(data)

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
            voiceProcessor.playbackDidFinish()

        case .interrupted:
            print("[Navi] Barge-in: flushing playback")
            isNaviSpeaking = false
            voiceProcessor.flush()

        case .setupComplete:
            print("[Navi] Setup complete — server ready")
            // AIDEV-NOTE: Gemini 3.1 does NOT support proactive audio or clientContent
            // turns. Sending clientContent causes immediate WebSocket disconnect.
            // The model will respond once server-side VAD detects user speech.

        case .goAway(let timeLeft):
            // AIDEV-TODO: Phase 4 will handle session rotation here.
            print("[Navi] GoAway received, time left: \(timeLeft ?? "unknown")")

        case .error(let error):
            // Auto-retry transient disconnects (server closes immediately after setup)
            let isImmediateDisconnect = sessionConnectedAt.map {
                Date().timeIntervalSince($0) < 5
            } ?? false
            if isImmediateDisconnect, autoRetryCount < maxAutoRetries {
                scheduleRetry(reason: "transient disconnect")
                return
            }

            print("[Navi] Event error: \(error.localizedDescription)")
            appendTranscript(speaker: "Error", text: error.localizedDescription, type: .error)
            showTranscriptPanel()
            sessionState = .error(error.localizedDescription)
            // Clean up so the user can start a fresh session
            await stopSession()
            // Restore the error state (stopSession sets .disconnected)
            sessionState = .error(error.localizedDescription)
        }
    }
}
