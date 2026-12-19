# Navigator (Navi) — Design Specification

> A native macOS pair programming companion powered by the Gemini Live API.
> Voice-first, screen-aware, always-on-top floating panel.

## Overview

Navigator (nicknamed "Navi", after the fairy companion from Zelda: Ocarina of Time) is a native macOS application that acts as a voice-based pair programming buddy. It connects to Google's Gemini Live API for real-time bidirectional audio conversation, with on-demand screen sharing so it can see what you're working on.

The app runs as a menubar item with an always-on-top floating panel. The user talks to Navi by voice, and Navi responds with spoken audio. When the user wants Navi to see their screen (e.g., "look at my screen"), the app captures the shared window/display and sends it as a JPEG frame to the API.

### Name & Personality

**Navigator / Navi** — inspired by Navi from The Legend of Zelda: Ocarina of Time. Navi is a fairy assigned to Link by the Great Deku Tree, acting as a companion and guide throughout the quest.

**Personality traits for the system instruction:**
- Friendly and direct — a companion, not an assistant
- Proactive when spotting issues, but respects the user's flow — no "Hey! Listen!" spam
- Concise — spoken responses should be brief, not lectures
- Technical but approachable — assumes competence, explains the "what" not the "why you should care"
- Light personality — can lean into the fairy companion vibe if the user does

**Default system instruction:**
```
You are Navi, a pair programming companion. You can hear the user and see their
screen when they share it. Keep responses concise and spoken — you're having a
conversation, not writing documentation. Be direct when you spot issues. Assume
the user is a senior engineer. When reviewing screen content, reference specific
line numbers and code elements you can see. Be friendly and helpful like a good
colleague sitting next to them.
```

## Architecture

```
Navigator.app (single process, single binary)
├── App Shell (SwiftUI)
│   ├── NavigatorApp.swift — @main entry, MenuBarExtra + floating panel scenes
│   ├── MenubarController — menubar icon, dropdown status/controls/settings
│   ├── FloatingPanel — pill ↔ expanded ↔ transcript states (NSPanel wrapper)
│   ├── WaveformView — real-time audio visualizer (full-width bar style)
│   ├── TranscriptView — scrolling conversation log with timestamps
│   └── SettingsView — tabbed preferences window
│
├── Media Layer
│   ├── AudioCapture — AVAudioEngine mic input → PCM 16kHz mono Int16
│   ├── AudioPlayback — PCM 24kHz queue with barge-in flush
│   └── ScreenCapture — ScreenCaptureKit, window/display picker, JPEG encoding
│
├── GeminiLiveClient (Swift Package)
│   ├── WebSocketTransport — URLSessionWebSocketTask, connection state
│   ├── SessionManager — connect, rotate, context summarization
│   ├── RealtimeStreams — async send for audio/video/text
│   ├── EventHandler — parse server responses into typed events
│   └── Models — Codable structs for the WebSocket protocol
│
├── AppCoordinator (central state actor)
│   ├── Owns: connection state, session state, timers, transcript history
│   ├── Arbitrates: audio capture ↔ playback ↔ session rotation
│   └── Single source of truth for all UI bindings
│
└── Settings & Auth
    ├── AuthProvider — API key (Keychain) or Vertex AI (gcloud ADC)
    └── PreferencesStore — @AppStorage backed preferences
```

### Key Data Flows

1. **Voice in:** Mic → `AudioCapture` (PCM 16kHz) → `GeminiLiveClient.sendAudio()` → WebSocket → Gemini API
2. **Voice out:** Gemini API → WebSocket → `EventHandler` → `.audioOutput(Data)` → `AudioPlayback` (PCM 24kHz) → Speaker
3. **Screen share:** User trigger → `ScreenCapture` grabs frame → JPEG encode → `GeminiLiveClient.sendVideo()` → Gemini API
4. **Transcript:** `EventHandler` → `.inputTranscription` / `.outputTranscription` → `TranscriptView`
5. **Barge-in:** User speaks over Navi → Gemini sends `.interrupted` → `AudioPlayback` flushes queue

## Gemini Live API Details

### Models

- **Primary:** `gemini-3.1-flash-live-preview` (128K context, best for sustained conversations)
- **Fallback:** `gemini-2.5-flash-native-audio-preview` (32K context)

### Endpoints

**AI Studio (API key auth):**
```
wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent?key={API_KEY}
```

**Vertex AI (Bearer token auth):**
```
wss://{region}-aiplatform.googleapis.com/ws/google.cloud.aiplatform.v1beta1.LlmBidirectionalStreamingService.BidiGenerateContent
```
With `Authorization: Bearer {token}` header.

> **Implementation note:** The exact Vertex AI WebSocket URL format should be verified against the latest docs during Phase 4 implementation. The AI Studio URL is confirmed from the reference examples.

### Session Configuration

```swift
// Conceptual — actual Codable struct in Models/
LiveConnectConfig(
    response_modalities: [.audio],
    speech_config: SpeechConfig(
        voice_config: VoiceConfig(
            prebuilt_voice_config: PrebuiltVoiceConfig(voice_name: "Puck")
        )
    ),
    system_instruction: Content(parts: [Part(text: naviSystemInstruction)]),
    input_audio_transcription: AudioTranscriptionConfig(),
    output_audio_transcription: AudioTranscriptionConfig(),
    realtime_input_config: RealtimeInputConfig(
        turn_coverage: "TURN_INCLUDES_ONLY_ACTIVITY"
    )
)
```

### Audio Format

- **Input:** Raw 16-bit PCM, 16kHz, mono, little-endian. MIME: `audio/pcm;rate=16000`
- **Output:** Raw 16-bit PCM, 24kHz, mono, little-endian

### Video/Screen Format

- Individual JPEG frames via `send_realtime_input(video:)`
- Max 1 FPS
- Configurable resolution (640x480, 1280x720, 1920x1080, native)
- Configurable JPEG quality (0.5–1.0, default 0.8)

### Session Limits

| Mode | Duration |
|------|----------|
| Audio only | 15 minutes |
| Audio + video | 2 minutes |

### Session Rotation

At ~13 minutes (audio-only) or ~90 seconds (with video):
1. Collect transcript history from the current session
2. Generate a structured summary (sections: Goal, Current Files/Lines, Decisions Made, Open Questions) — not a single paragraph, to minimize context drift
3. Open new session with the summary prepended to the system instruction
4. Show "Refreshing Context..." state in the panel (thinking dot) — rotation takes 2-5 seconds and should not pretend to be seamless
5. Resume session once new WebSocket is connected with summary injected
6. Handle `go_away` events from the API as a trigger for early rotation

### WebSocket Protocol Messages

**Opening a session (first message after WebSocket connect):**

> **IMPORTANT: The Gemini Live WebSocket API uses camelCase field names, NOT snake_case.** The Python SDK reference examples use snake_case because the SDK handles conversion internally. When working with the raw WebSocket protocol (as we do in Swift), all JSON keys must be camelCase. Swift's default Codable encoding handles this correctly — do NOT add CodingKeys enums that map to snake_case.

```json
{
  "setup": {
    "model": "models/gemini-3.1-flash-live-preview",
    "generationConfig": {
      "responseModalities": ["AUDIO"],
      "speechConfig": {
        "voiceConfig": {
          "prebuiltVoiceConfig": { "voiceName": "Puck" }
        }
      }
    },
    "systemInstruction": {
      "parts": [{ "text": "You are Navi..." }]
    },
    "realtimeInputConfig": {
      "turnCoverage": "TURN_INCLUDES_ONLY_ACTIVITY"
    },
    "inputAudioTranscription": {},
    "outputAudioTranscription": {}
  }
}
```

> **Implementation note:** The exact setup message schema should be verified against the WebSocket tutorial docs. The Python SDK abstracts this via `client.aio.live.connect()` — for raw WebSocket, we send this JSON as the first message after the WSS handshake completes.

**Sending audio:**
```json
{
  "realtimeInput": {
    "audio": {
      "data": "<base64 PCM>",
      "mimeType": "audio/pcm;rate=16000"
    }
  }
}
```

**Sending video (screen frame):**
```json
{
  "realtimeInput": {
    "video": {
      "data": "<base64 JPEG>",
      "mimeType": "image/jpeg"
    }
  }
}
```

**Receiving audio output:**
Server sends `serverContent.modelTurn.parts[].inlineData.data` as base64-encoded PCM bytes.

**Receiving transcriptions:**
- `serverContent.inputTranscription.text` — what the user said
- `serverContent.outputTranscription.text` — what Navi said

**Events:**
- `serverContent.turnComplete` — Navi finished speaking
- `serverContent.interrupted` — user barged in
- `goAway` — session ending soon

### Typed Event Model

```swift
enum GeminiEvent {
    case audioOutput(Data)
    case inputTranscription(String)
    case outputTranscription(String)
    case turnComplete
    case interrupted
    case goAway
    case error(GeminiError)
}
```

## UI Design

### Floating Panel — Three States

The panel is an `NSPanel` with `.floating` window level and `.nonactivatingPanel` style (doesn't steal focus). Uses `NSVisualEffectView` with `.hudWindow` material for translucent dark glass.

**See mockups:** `docs/design/mockups/`

#### State 1: Pill (default)
- ~220px wide, pill-shaped (border-radius 24px)
- Status dot (green = listening, yellow = thinking, red = error)
- Full-width mini waveform
- Mic mute + stop session buttons
- Click to expand

#### State 2: Expanded
- ~280px wide, rounded rect (border-radius 14px)
- Header: status dot + state label ("Listening") + "Navi" title + collapse chevron
- Dark box containing full-width waveform (full height)
- Control row: mic, screen share, transcript toggle, stop
- Active controls highlight: screen share → green border, transcript → blue border

#### State 3: Expanded + Transcript
- ~300px wide
- Same dark box — waveform compresses and pins to top with subtle 1px separator
- Transcript scrolls below waveform in the same dark box
- Transcript entries: speaker label (You / Navi), timestamp, message text
- User messages: white text. Navi messages: blue text.
- Code references in Navi's messages use inline code styling

#### Transitions
- **Pill → Expanded:** `matchedGeometryEffect`, border-radius morphs 24px → 14px, spring animation
- **Transcript toggle:** Dark box grows/shrinks with `withAnimation(.spring)`, waveform slides up
- **Expanded → Pill:** Collapse chevron or Escape key

#### Window Behavior
- Always-on-top (`.floating` level)
- Draggable, remembers position between launches
- `nonactivatingPanel` — never steals focus from IDE/terminal
- Follows active Space/desktop

### Menubar

`MenuBarExtra` with `.window` style (macOS 13+). Icon: `waveform.circle` SF Symbol.

**Dropdown contents:**
- Session status: connected/disconnected, time remaining, session count
- Auth status: active mode, token expiry countdown (Vertex AI)
- Quick toggles: mic mute, screen share on/off
- Screen share picker: launches `SCContentSharingPicker`
- Settings: opens preferences window
- Quit

### Settings Window

Standard macOS preferences with tabs:

**General:**
- Launch at login
- Default panel state (pill / expanded)
- Default transcript on/off

**API:**
- Auth mode toggle: API Key vs Vertex AI
- API key field (stored in Keychain)
- GCP project ID, region (for Vertex AI)
- Connection status indicator
- Token expiry display (Vertex AI)

**Audio:**
- Input device selection
- Output device selection
- Voice selection (Puck, Charon, Kore, Aoede, etc.)

**Screen:**
- Capture resolution: 640x480, 1280x720, 1920x1080, native
- JPEG quality slider (0.5–1.0)
- Screen share mode: on-demand (default) vs continuous (1 FPS)

**Personality:**
- System instruction text editor with Navi default
- Editable for customization

## Media Layer

### AudioCapture

- `AVAudioEngine` with tap on `inputNode`
- Mic's native sample rate (typically 44.1kHz or 48kHz) downsampled to 16kHz
- Convert `Float32` → `Int16` PCM
- Chunk at ~100ms intervals
- Feed chunks to `GeminiLiveClient.sendAudio()`
- Mic device selection via CoreAudio `AudioHardware` APIs (note: `AVAudioSession` is iOS-only — do not use on macOS)
- Expose `isCapturing` state for UI binding

### AudioPlayback

- Queue-based: PCM chunks from `EventHandler` queued for sequential playback
- `AVAudioPlayerNode` with `AVAudioEngine`
- Input format: 24kHz mono Int16 PCM, upsample to device rate if needed
- **Barge-in:** On `.interrupted` event, stop current playback and flush queue
- Speaker device selection via CoreAudio `AudioHardware` APIs (not `AVAudioSession`)
- Use Apple `Accelerate` framework (`vDSP_vfix16`) for Float32→Int16 conversion — pure Swift loops will cause CPU spikes and audio dropouts
- Expose `isPlaying` state for UI binding (waveform animation)
- **Note:** macOS does not provide system-level acoustic echo cancellation. Initial version assumes headphone use. AEC can be explored as a future enhancement.

### ScreenCapture

- `SCShareableContent.getExcludingDesktopWindows()` to enumerate available targets
- `SCContentSharingPicker` for native macOS window/display picker UI
- `SCStream` with `SCStreamConfiguration`:
  - Width/height from resolution preset
  - `minimumFrameInterval`: `CMTime(value: 1, timescale: 1)` for 1 FPS
  - Frame output via `SCStreamOutput` delegate → `CMSampleBuffer`
- Convert `CMSampleBuffer` → `CGImage` → JPEG `Data` at configured quality
- **On-demand mode (default):** Buffer latest frame locally. Send on trigger (voice keyword or button).
- **Continuous mode:** Send every frame at 1 FPS. Note: triggers 2-minute session limit.
- Exclude Navigator's own window from capture

### Required Permissions

| Permission | Info.plist Key | Purpose |
|-----------|---------------|---------|
| Microphone | `NSMicrophoneUsageDescription` | Voice input |
| Screen Recording | `NSScreenCaptureUsageDescription` | Screen sharing |

## Authentication

### API Key Mode

- User enters API key in Settings → API tab
- Stored in macOS Keychain via Security framework
- Appended as `?key={API_KEY}` query parameter on WebSocket URL
- Validated on save by attempting a WebSocket handshake

### Vertex AI Mode

- Shells out to `gcloud auth print-access-token` to obtain OAuth2 Bearer token
- **PATH handling:** macOS GUI apps launched via Spotlight/Finder do not inherit shell PATH. The app must either: allow the user to specify the absolute path to `gcloud` in Settings, or execute via a shell wrapper that sources `~/.zprofile` / `~/.zshrc` first.
- Token sent as `Authorization: Bearer {token}` header on WebSocket connection
- Periodically check token validity via `gcloud auth print-access-token --format=json` (includes expiry)
- Display time-to-expiry in menubar (e.g., "Token: 4h 22m")
- On expired/missing token: warning state, prompt user to run `gcloud auth application-default login`
- Detect `gcloud` CLI presence at startup — surface helpful message if not found
- Requires GCP project ID and region in settings (default: `us-central1`)

### First Launch

1. Settings window opens automatically to API tab (no auth configured)
2. User picks auth mode and enters credentials
3. App validates connection (WebSocket handshake test)
4. On success, pill appears and session starts

## GeminiLiveClient Swift Package

### Package Structure

```
GeminiLiveClient/
├── Package.swift
├── Sources/
│   └── GeminiLiveClient/
│       ├── WebSocketTransport.swift
│       ├── SessionManager.swift
│       ├── RealtimeStreams.swift
│       ├── EventHandler.swift
│       └── Models/
│           ├── LiveConnectConfig.swift
│           ├── ServerContent.swift
│           ├── RealtimeInput.swift
│           └── GeminiEvent.swift
└── Tests/
    └── GeminiLiveClientTests/
        ├── WebSocketTransportTests.swift
        ├── SessionManagerTests.swift
        └── EventHandlerTests.swift
```

### WebSocketTransport

- Wraps `URLSessionWebSocketTask`
- Two endpoint constructors: AI Studio (API key) and Vertex AI (Bearer token)
- Exposes `AsyncStream<ConnectionState>`: `.connecting`, `.connected`, `.disconnected(reason)`
- **Strict ping/pong keepalive every 15 seconds** — `URLSessionWebSocketTask` is known to drop connections silently without active keepalive
- Auto-reconnect with exponential backoff on unexpected disconnect
- Thread-safe send via actor isolation (preferred) or serial queue

### SessionManager

- Opens session with `LiveConnectConfig`
- Tracks session start time, calculates time remaining
- **Session rotation:** At threshold (13min audio / 90s video), summarizes transcript and opens new session
- Handles `go_away` events as rotation trigger
- Exposes session metadata: `timeRemaining`, `sessionCount`, `isVideoActive`
- Manages the lifecycle: `start()`, `stop()`, `rotateSession()`

### RealtimeStreams

Three async send methods:
```swift
func sendAudio(_ data: Data) async throws
func sendVideo(_ data: Data) async throws
func sendText(_ text: String) async throws
```

Each encodes the data into the appropriate JSON wrapper and sends via `WebSocketTransport`.

### EventHandler

Parses incoming WebSocket messages and emits `AsyncStream<GeminiEvent>`:
- Deserialize JSON messages from server
- Extract audio data from `server_content.model_turn.parts[].inline_data`
- Extract transcriptions from `server_content.input_transcription` / `output_transcription`
- Detect `turn_complete`, `interrupted`, `go_away` signals
- Surface errors as `GeminiEvent.error`

## Build Sequence

### Phase 1 — Skeleton + Audio Only

Get a working voice conversation with Gemini.

1. Create `GeminiLiveClient` Swift Package in the project
2. Implement `Models/` — all Codable structs for the WebSocket protocol
3. Implement `WebSocketTransport` — connect, send, receive
4. Implement `EventHandler` — parse server messages into `GeminiEvent`
5. Implement `AudioCapture` — mic → PCM chunks
6. Implement `AudioPlayback` — PCM queue → speaker, with barge-in flush
7. Wire up: mic → client → API → client → speaker
8. `AuthProvider` — API key mode only
9. Minimal UI — pill with waveform and connect/disconnect
10. Test: have a voice conversation with Navi

**Commit checkpoints:** After steps 4, 6, 8, and 10.

### Phase 2 — Full UI

Build out the panel states and menubar.

1. `FloatingPanel` — NSPanel wrapper with `.floating` level, vibrancy
2. Pill state with waveform visualization
3. Expanded state with controls
4. Transcript toggle with unified dark box layout
5. State machine and animations (pill ↔ expanded, transcript slide)
6. `MenubarController` — MenuBarExtra with status and controls
7. `SettingsView` — tabbed preferences (General, API, Audio)
8. `PreferencesStore` — @AppStorage bindings
9. Panel position persistence

**Commit checkpoints:** After steps 3, 5, 7, and 9.

### Phase 3 — Screen Sharing

Add visual context.

1. `ScreenCapture` — ScreenCaptureKit integration
2. Window/display picker via `SCContentSharingPicker`
3. Frame capture → JPEG encoding at configured resolution/quality
4. On-demand mode: buffer frame, send on trigger
5. Screen share button in panel, status indicator
6. Screen tab in Settings (resolution, quality)

**Commit checkpoints:** After steps 3 and 6.

> **Note:** Continuous screen mode (1 FPS) is deferred — the 2-minute video session limit makes it impractical for v1. On-demand is the primary mode.

### Phase 4 — Vertex AI + Session Management

Production-grade auth and long sessions.

1. Vertex AI auth — gcloud token retrieval, expiry tracking
2. Auth mode toggle in Settings
3. Token expiry display in menubar
4. Re-auth prompts when token expires
5. Session rotation with context summarization
6. GoAway event handling
7. Session timer in menubar
8. Rotation indicator in panel

**Commit checkpoints:** After steps 4, 6, and 8.

### Phase 5 — Polish & Distribution

1. Launch at login (`SMAppService`)
2. First launch onboarding flow
3. Audio device selection in Settings
4. Voice selection
5. Global keyboard shortcuts (mute, push-to-talk)
6. App icon and branding
7. README, LICENSE, CONTRIBUTING
8. Code signing and notarization

**Commit checkpoints:** After steps 2, 5, and 8.

## Xcode Build & Test Guide

### Building

**From Xcode:**
- Open `Navigator.xcodeproj`
- Select the `Navigator` scheme and "My Mac" as destination
- `Cmd+B` to build, `Cmd+R` to build and run

**From CLI:**
```bash
cd ~/Code/Personal/Navigator
xcodebuild -scheme Navigator -destination 'platform=macOS' build
```

### Running Tests

**From Xcode:**
- `Cmd+U` to run all tests (NavigatorTests + NavigatorUITests)

**From CLI:**
```bash
xcodebuild -scheme Navigator -destination 'platform=macOS' test
```

### Adding the Swift Package

The `GeminiLiveClient` Swift Package should be added as a local package:
1. In Xcode: File → Add Package Dependencies → Add Local → select the `GeminiLiveClient/` directory
2. Or in `Package.swift`, reference it as a local dependency

### Common Issues

- **Screen Recording permission:** On first run, macOS will prompt. The app must be restarted after granting.
- **Microphone permission:** Same — prompt on first use.
- **Signing:** For local development, "Sign to Run Locally" is sufficient. For distribution, a Developer ID certificate is needed.
- **macOS version:** Minimum target macOS 14 (Sonoma) for latest ScreenCaptureKit and MenuBarExtra features.

## Dependencies

**Zero third-party dependencies.** Everything uses Apple-native frameworks:

| Component | Framework |
|-----------|-----------|
| UI | SwiftUI |
| Floating panel | AppKit (NSPanel, NSVisualEffectView) |
| Menubar | SwiftUI MenuBarExtra |
| WebSocket | Foundation (URLSessionWebSocketTask) |
| Audio capture | AVFAudio (AVAudioEngine) |
| Audio playback | AVFAudio (AVAudioPlayerNode) |
| Screen capture | ScreenCaptureKit |
| JSON parsing | Foundation (Codable, JSONDecoder/Encoder) |
| Keychain | Security framework |
| Settings | SwiftUI (@AppStorage) |

## Reference Materials

- [Gemini Live API docs](https://ai.google.dev/gemini-api/docs/live)
- [Gemini Live API examples (GitHub)](https://github.com/google-gemini/gemini-live-api-examples)
- [Reference Python implementation](https://github.com/google-gemini/gemini-live-api-examples/blob/main/gemini-live-genai-python-sdk/gemini_live.py) — the `GeminiLive` class shows the exact WebSocket protocol, queue architecture, and event handling
- [Reference media handler](https://github.com/google-gemini/gemini-live-api-examples/blob/main/gemini-live-genai-python-sdk/frontend/media-handler.js) — shows screen capture at 1 FPS, JPEG encoding, audio PCM handling
- [Apple ScreenCaptureKit docs](https://developer.apple.com/documentation/screencapturekit)
- [Apple AVAudioEngine docs](https://developer.apple.com/documentation/avfaudio/avaudioengine)
- [Apple MenuBarExtra docs](https://developer.apple.com/documentation/swiftui/menubarextra)
- UI mockups in `docs/design/mockups/` (HTML files viewable in browser)

## Consensus Review Notes

This spec was reviewed by GPT-5.2 (critical stance) and Gemini 3 Pro (neutral stance) on 2026-03-27.

**Scores:** GPT-5.2: 7/10, Gemini 3 Pro: 9/10

**Issues addressed in this spec revision:**
- Replaced `AVAudioSession` (iOS-only) with CoreAudio `AudioHardware` APIs for macOS device selection
- Added `AppCoordinator` actor as central state owner to prevent distributed state race conditions
- Added `Accelerate` framework (`vDSP`) requirement for audio format conversion
- Changed session rotation from "seamless" to explicit "Refreshing Context..." UI state (2-5s budget)
- Added gcloud PATH handling guidance (user-configurable path or shell wrapper)
- Added strict WebSocket ping/pong keepalive (every 15s)
- Improved rotation summaries to structured format (Goal/Files/Decisions/Open Questions)
- Deferred continuous screen mode to post-v1
- Added echo cancellation note (headphones assumed for v1)

**Items verified during Phase 1 implementation (2026-03-27):**
- ~~Setup message JSON nesting~~ — VERIFIED: `generationConfig` wrapping is correct (camelCase)
- ~~Event shapes~~ — VERIFIED: `serverContent.modelTurn.parts[].inlineData.data` confirmed
- ~~Empty `{}` transcription config~~ — VERIFIED: works as "enable with defaults"
- ~~`turn_coverage` field name~~ — VERIFIED: `turnCoverage: "TURN_INCLUDES_ONLY_ACTIVITY"` (camelCase)
- `goAway` behavior during mid-turn — not yet tested
- NSPanel `collectionBehavior` settings — deferred to Phase 2

**Phase 1 bugs found and fixed:**
1. **camelCase vs snake_case (CRITICAL):** All JSON field names must be camelCase. The Python SDK examples use snake_case because the SDK converts internally. Swift Codable's default camelCase encoding is correct — do NOT add CodingKeys for snake_case mapping.
2. **AsyncStream computed property:** Creating AsyncStream as a computed property causes nil continuation — use `AsyncStream.makeStream()` stored as instance properties.
3. **Echo mitigation needed:** Without AEC, mic picks up speaker output. Added `isNaviSpeaking` flag to suppress mic sending during playback. Barge-in disabled as trade-off.

**Phase 1 status:** Complete. End-to-end voice conversation works. 21 tests pass.

**Phase 2 bugs found and fixed:**
1. **generationComplete vs turnComplete:** Newer Gemini API versions send `generationComplete` instead of `turnComplete` to signal end of model output. Must handle both — without it, `isNaviSpeaking` stays true permanently, suppressing all mic audio.
2. **AsyncStream shutdown cascade:** Both `messageContinuation.finish()` (WebSocketTransport) and `eventContinuation.finish()` (SessionManager) must be called on disconnect. Without this, `for await` loops hang forever, preventing clean reconnection.
3. **Native audio models reject `speechConfig.languageCode`:** Server accepts setup then immediately closes connection. `TranscriptionConfig` must also remain an empty struct. Language is controlled entirely via system instructions.
4. **Transient first-connection failures:** Server sometimes closes WebSocket immediately after `setupComplete` (possibly rate limiting). Added auto-retry: if disconnect within 5s, retry up to 2x with 1s delay.
5. **Model hallucinates screen awareness:** System instruction claimed Navi could see the screen (Phase 3 feature). Model was hallucinating screen context. Removed screen-sharing claims, added "You cannot see the user's screen."
6. **Model has no clock:** Hallucinates times. Now injects current time + timezone into system instruction at session start.

**Phase 2 status:** Complete. Full UI with NSPanel vibrancy, pill/expanded/transcript states, settings, language control, session stability. Latest commit: 90cee57.
