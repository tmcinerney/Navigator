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

    // MARK: - Components

    let authProvider = AuthProvider()
    let audioCapture = AudioCapture()
    let audioPlayback = AudioPlayback()
    private var sessionManager: SessionManager?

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
        guard let apiKey = authProvider.apiKey, !apiKey.isEmpty else {
            sessionState = .error("No API key configured")
            return
        }

        sessionState = .connecting
        transcript = []

        let manager = SessionManager()
        self.sessionManager = manager

        do {
            try await manager.start(
                apiKey: apiKey,
                systemInstruction: defaultSystemInstruction
            )

            // Start audio capture
            try audioCapture.start()
            try audioPlayback.start()

            sessionState = .connected

            // Start sending mic audio to Gemini
            startAudioSendLoop(manager: manager)

            // Start processing events from Gemini
            startEventProcessing(manager: manager)

        } catch {
            sessionState = .error(error.localizedDescription)
        }
    }

    /// Stop the current session.
    func stopSession() async {
        audioSendTask?.cancel()
        eventProcessTask?.cancel()
        audioSendTask = nil
        eventProcessTask = nil

        audioCapture.stop()
        audioPlayback.stop()
        await sessionManager?.stop()
        sessionManager = nil
        sessionState = .disconnected
    }

    /// Toggle mute on the microphone.
    func toggleMute() {
        if audioCapture.isCapturing {
            audioCapture.stop()
        } else {
            try? audioCapture.start()
        }
    }

    // MARK: - Private

    private func startAudioSendLoop(manager: SessionManager) {
        audioSendTask = Task {
            for await chunk in audioCapture.audioChunks {
                guard !Task.isCancelled else { break }
                try? await manager.sendAudio(chunk)
            }
        }
    }

    private func startEventProcessing(manager: SessionManager) {
        eventProcessTask = Task {
            let events = await manager.events
            for await event in events {
                guard !Task.isCancelled else { break }
                await handleEvent(event)
            }
        }
    }

    private func handleEvent(_ event: GeminiEvent) async {
        switch event {
        case .audioOutput(let data):
            audioPlayback.schedule(data)

        case .inputTranscription(let text):
            transcript.append((speaker: "You", text: text, time: Date()))

        case .outputTranscription(let text):
            transcript.append((speaker: "Navi", text: text, time: Date()))

        case .turnComplete:
            break // Could update UI state if needed

        case .interrupted:
            audioPlayback.flush()

        case .goAway:
            // AIDEV-TODO: Phase 4 will handle session rotation here.
            break

        case .error(let error):
            sessionState = .error(error.localizedDescription)
        }
    }
}
