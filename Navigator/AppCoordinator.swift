import AVFAudio
import Foundation
import GeminiLiveClient
import SwiftUI

/// Central state coordinator for the Navigator app.
/// Owns the session, audio pipeline, transcript, and connection state.
/// All UI observes this single source of truth.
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
    private(set) var transcript: [(speaker: String, text: String, time: Date)] = []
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
    private var sessionManager: SessionManager?
    // AIDEV-NOTE: Single shared AVAudioEngine for both capture and playback.
    // Two separate engines conflict on the same hardware, causing -10877 errors.
    private var sharedAudioEngine: AVAudioEngine?

    // MARK: - Tasks

    private var audioSendTask: Task<Void, Never>?
    private var eventProcessTask: Task<Void, Never>?

    // MARK: - Configuration

    let defaultSystemInstruction = """
    You are Navi, a pair programming companion. You can hear the user and see their \
    screen when they share it. Keep responses concise and spoken — you're having a \
    conversation, not writing documentation. Be direct when you spot issues. Assume \
    the user is a senior engineer. When reviewing screen content, reference specific \
    line numbers and code elements you can see. Be friendly and helpful like a good \
    colleague sitting next to them.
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
        let systemInstruction = (customInstruction?.isEmpty ?? true)
            ? defaultSystemInstruction
            : customInstruction!

        do {
            print("[Navi] Connecting to Gemini Live API (voice: \(voiceName))...")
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

    // MARK: - Private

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
            transcript.append((speaker: "You", text: text, time: Date()))

        case .outputTranscription(let text):
            print("[Navi] Navi: \(text)")
            transcript.append((speaker: "Navi", text: text, time: Date()))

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
            print("[Navi] Event error: \(error.localizedDescription)")
            sessionState = .error(error.localizedDescription)
            // Clean up so the user can start a fresh session
            await stopSession()
            // Restore the error state (stopSession sets .disconnected)
            sessionState = .error(error.localizedDescription)
        }
    }
}
