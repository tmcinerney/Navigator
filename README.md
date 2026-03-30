# Navigator (Navi)

A native macOS pair programming companion powered by Google's Gemini Live API. Talk to Navi by voice, share your screen, and get real-time spoken feedback on your code.

## Why "Navigator"?

In pair programming, the **navigator** is the person who isn't typing — they watch the screen, think about the bigger picture, and guide the driver through design decisions and bugs. That's exactly what this app does.

The nickname **Navi** comes from the fairy companion in *The Legend of Zelda: Ocarina of Time*. Navi is assigned to Link by the Great Deku Tree, following him through the entire quest — offering context-aware guidance, highlighting points of interest, and (yes) occasionally being a bit too eager with the "Hey! Listen!" We took the helpful parts and left the interrupting behind.

## What It Does

- **Voice conversation** — Bidirectional audio via the Gemini Live API. Talk naturally, interrupt (barge-in), and hear spoken responses.
- **Screen sharing** — Share a window or display. Say "look at my screen" and Navi sees a high-resolution capture of what you're working on.
- **Always-on-top panel** — A floating companion that never steals focus from your IDE or terminal. Pill mode for minimal footprint, expanded mode with waveform and controls, transcript toggle for conversation history.
- **Native macOS** — Built with SwiftUI and AppKit. NSPanel with vibrancy, ScreenCaptureKit for capture, Voice Processing I/O AudioUnit for echo-suppressed audio. Zero third-party dependencies.

## Features

- Bidirectional voice with real-time waveform visualization
- On-demand screen capture via ScreenCaptureKit (configurable resolution and JPEG quality)
- Client-side OCR and Accessibility API for enhanced screen context
- Floating pill / expanded / transcript panel states with spring animations
- Menubar controls with session status
- Configurable voice (Puck, Charon, Kore, Aoede, Fenrir, Leda)
- Multi-language support (13 languages via system instructions)
- Customizable assistant name and personality (system instruction editor)
- API key storage in macOS Keychain
- Echo suppression via VPIO AudioUnit with playback pre-buffering
- Auto-retry for transient connection failures

## Requirements

- macOS 14 (Sonoma) or later
- A [Google Gemini API key](https://aistudio.google.com/apikey)
- Xcode 16+ (to build from source)

## Getting Started

1. Clone the repo and open `Navigator.xcodeproj` in Xcode
2. Build and run (`Cmd+R`)
3. Click the menubar icon (waveform) and enter your Gemini API key
4. Click "Start Session" or press the play button in the pill
5. Start talking

To share your screen, expand the pill and click the display icon. Say "look at my screen" and Navi will describe what she sees.

## Architecture

```
Navigator.app (single process, single binary)
├── App Shell (SwiftUI + AppKit)
│   ├── NavigatorApp         — MenuBarExtra + FloatingPanelController
│   ├── FloatingPanelController — NSPanel with vibrancy, non-activating
│   ├── PillView / ExpandedView / TranscriptView — three panel states
│   └── SettingsView         — tabbed preferences (General, API, Audio, Screen, Personality)
│
├── Audio
│   └── VoiceProcessor       — Unified VPIO AudioUnit for capture + playback + echo suppression
│
├── Screen
│   ├── ScreenCapture        — ScreenCaptureKit wrapper, 1 FPS JPEG capture
│   ├── ScreenAccessibility  — Accessibility API for window titles, selected text
│   └── ScreenOCR            — Client-side OCR for screen context
│
├── GeminiLiveClient (Swift Package)
│   ├── WebSocketTransport   — URLSessionWebSocketTask with ping/pong keepalive
│   ├── SessionManager       — Session lifecycle, setup, video/audio send
│   ├── EventHandler         — Parse server JSON into typed GeminiEvent stream
│   └── Models               — Codable structs for the WebSocket protocol
│
├── Auth
│   └── AuthProvider         — API key via macOS Keychain
│
└── AppCoordinator           — Central state actor, owns all components
```

Zero third-party dependencies. Everything uses Apple-native frameworks: SwiftUI, AppKit, AVFAudio, AudioToolbox, ScreenCaptureKit, Vision, Accessibility, Security, Foundation.

## Gemini Live API Notes

- Uses the `gemini-3.1-flash-live-preview` model (128K context)
- Audio: 16kHz mono Int16 PCM input, 24kHz mono Int16 PCM output
- Video: JPEG frames at max 1 FPS via `sendRealtimeInput`
- **The raw WebSocket protocol uses camelCase JSON** (not snake_case like the Python SDK)
- Audio-only sessions: 15 minutes. Sessions with video frames: 2 minutes.
- On-demand screen capture avoids the 2-minute limit until a frame is actually sent

## Roadmap

- [ ] **Phase 4** — Vertex AI authentication (gcloud ADC), session rotation with context summarization
- [ ] **Phase 5** — Launch at login, global keyboard shortcuts, code signing, notarization

## License

MIT

## Credits

Built by [Travers McInerney](https://github.com/tmcinerney) with help from Claude (Anthropic), ChatGPT (OpenAI), and Gemini (Google) for design review and consensus.
