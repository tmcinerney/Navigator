# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What Is This

Navigator (Navi) is a native macOS menubar app for voice-based pair programming with Google's Gemini Live API. Bidirectional audio conversation with on-demand screen sharing (future phase). Zero third-party dependencies.

## Build & Test

```bash
# Build (or Cmd+B in Xcode)
xcodebuild -scheme Navigator -destination 'platform=macOS' build

# GeminiLiveClient SPM tests (21 tests) — run from package directory
cd GeminiLiveClient && swift test

# Navigator app tests — run from Xcode (Cmd+U) or:
xcodebuild -scheme Navigator -destination 'platform=macOS' test
```

The Xcode MCP tools (`BuildProject`, `RunAllTests`, `RunSomeTests`) are the preferred way to build and test when running inside Xcode.

## Project Settings

- **Swift 5.0** with `SWIFT_APPROACHABLE_CONCURRENCY = YES` (structured concurrency, `@MainActor` default isolation)
- **macOS 26.3** deployment target (app), **macOS 14+** (SPM package)
- **App Sandbox** enabled with entitlements: microphone, network client, read-only file access
- API key stored in macOS Keychain, entered via menubar dropdown

## Architecture

Two build targets in one Xcode project:

**`GeminiLiveClient`** — local Swift package (`GeminiLiveClient/`). Handles the Gemini Live WebSocket protocol. No UI, no audio, no platform dependencies beyond Foundation.
- `WebSocketTransport` — URLSessionWebSocketTask wrapper, async message stream
- `SessionManager` — session lifecycle, sends setup config, exposes `AsyncStream<GeminiEvent>`
- `EventHandler` — parses server JSON into typed `GeminiEvent` enum cases
- `Models/` — Codable structs for the wire protocol (setup, realtime input, server content)

**`Navigator`** — the macOS app. SwiftUI scenes (MenuBarExtra + floating Window).
- `AppCoordinator` — **central state owner**. Owns session lifecycle, audio pipeline, transcript. All UI observes this single `@Observable` object.
- `AudioCapture` — AVAudioEngine mic → 16kHz mono Int16 PCM via AVAudioConverter + Accelerate/vDSP
- `AudioPlayback` — schedules 24kHz Int16 PCM buffers from Gemini, supports barge-in flush
- `AuthProvider` / `KeychainHelper` — API key storage
- `PillView` / `WaveformView` — minimal floating pill UI

Data flow: `AudioCapture` → `AsyncStream<Data>` → `AppCoordinator` send loop → `SessionManager.sendAudio()` → WebSocket → Gemini. Return path: WebSocket → `EventHandler.parse()` → `AsyncStream<GeminiEvent>` → `AppCoordinator` event loop → `AudioPlayback.schedule()`.

## Key Conventions

- **Gemini API uses camelCase JSON** — no `CodingKeys` enums needed on model structs (Swift property names already match). This was a critical bug: snake_case CodingKeys caused silent failures.
- **`AIDEV-` anchor comments** — `AIDEV-NOTE:`, `AIDEV-TODO:`, `AIDEV-QUESTION:` mark important context for AI and humans. Search for these before editing nearby code. Never remove `AIDEV-NOTE`s without explicit instruction.
- **Echo mitigation** — mic audio sending is suppressed while Navi is speaking (`isNaviSpeaking` flag in AppCoordinator). This is a workaround because AEC/voice processing requires capture and playback on the same AVAudioEngine, but they currently run on separate engines.
- **No Combine** — use Swift async/await and AsyncStream throughout.

## Phased Roadmap

Plans live in `docs/design/plans/`. The design spec is `docs/design/spec.md`.

- **Phase 1** (complete): Audio skeleton — bidirectional voice, GeminiLiveClient SPM, minimal pill UI
- **Phase 2** (planned): Full UI — NSPanel floating panel, pill/expanded/transcript states, settings
- **Phase 3**: Screen sharing via ScreenCaptureKit
- **Phase 4**: Vertex AI migration, session rotation, context summarization
- **Phase 5**: Polish, launch-at-login, signing, notarization
