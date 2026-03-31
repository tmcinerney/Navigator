import SwiftUI
import Cocoa

/// A click-to-record keyboard shortcut field for Settings.
/// Shows the current combo as text; click "Record" to capture a new one.
struct ShortcutRecorderView: View {
    let label: String
    let defaultCombo: KeyCombo
    let userDefaultsKey: String
    var hotkeyManager: HotkeyManager?
    var onChange: (() -> Void)?

    @State private var currentCombo: KeyCombo?
    @State private var isRecording: Bool = false

    private var displayCombo: KeyCombo {
        currentCombo ?? defaultCombo
    }

    var body: some View {
        HStack {
            Text(label)

            Spacer()

            if isRecording {
                KeyCaptureRepresentable { combo in
                    if let combo, combo.hasModifier {
                        currentCombo = combo
                        combo.save(to: userDefaultsKey)
                        onChange?()
                    }
                    hotkeyManager?.isRecordingShortcut = false
                    isRecording = false
                }
                .frame(width: 1, height: 1)
                .opacity(0)

                Text("Press shortcut...")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(.yellow.opacity(0.15))
                            .stroke(.yellow.opacity(0.4), lineWidth: 1)
                    )

                Button("Cancel") {
                    hotkeyManager?.isRecordingShortcut = false
                    isRecording = false
                }
                .font(.caption)
            } else {
                Text(displayCombo.displayString)
                    .font(.system(size: 12, design: .monospaced))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(.primary.opacity(0.06))
                            .stroke(.primary.opacity(0.15), lineWidth: 1)
                    )

                Button("Record") {
                    hotkeyManager?.isRecordingShortcut = true
                    isRecording = true
                }
                .font(.caption)

                if currentCombo != nil && currentCombo != defaultCombo {
                    Button("Reset") {
                        currentCombo = defaultCombo
                        defaultCombo.save(to: userDefaultsKey)
                        onChange?()
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
        .onAppear {
            currentCombo = KeyCombo.load(from: userDefaultsKey)
        }
    }
}

// MARK: - NSView Key Capture

/// An invisible NSView that becomes first responder to capture the next keyDown event.
/// AIDEV-NOTE: SwiftUI doesn't natively support raw key event capture in Forms,
/// so we bridge to AppKit via NSViewRepresentable.
private struct KeyCaptureRepresentable: NSViewRepresentable {
    let onCapture: (KeyCombo?) -> Void

    func makeNSView(context: Context) -> KeyCaptureNSView {
        let view = KeyCaptureNSView()
        view.onCapture = onCapture
        // Become first responder on next run loop tick so the view is in the hierarchy
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        return view
    }

    func updateNSView(_ nsView: KeyCaptureNSView, context: Context) {
        nsView.onCapture = onCapture
    }
}

private final class KeyCaptureNSView: NSView {
    var onCapture: ((KeyCombo?) -> Void)?

    override var acceptsFirstResponder: Bool { true }

    // AIDEV-NOTE: Modifier combos (Cmd+Shift+M) arrive as performKeyEquivalent,
    // NOT keyDown. We must capture here or the event is swallowed silently.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mask: NSEvent.ModifierFlags = [.command, .option, .control, .shift]
        let mods = event.modifierFlags.intersection(mask)

        // Escape cancels recording
        if event.keyCode == 53 {
            onCapture?(nil)
            return true
        }

        // Require at least one modifier — reject bare keys
        guard !mods.isEmpty else { return false }

        let combo = KeyCombo(keyCode: event.keyCode, modifiers: mods.rawValue)
        onCapture?(combo)
        return true
    }

    override func keyDown(with event: NSEvent) {
        // Fallback for non-modifier keys (shouldn't normally reach here during recording)
        let mask: NSEvent.ModifierFlags = [.command, .option, .control, .shift]
        let mods = event.modifierFlags.intersection(mask)

        if event.keyCode == 53 {
            onCapture?(nil)
            return
        }

        guard !mods.isEmpty else { return }

        let combo = KeyCombo(keyCode: event.keyCode, modifiers: mods.rawValue)
        onCapture?(combo)
    }
}
