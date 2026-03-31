import Cocoa

/// Registers global and local keyboard event monitors for hotkey dispatch.
/// AIDEV-NOTE: Global monitor requires Accessibility permission (already requested for AX polling).
/// Local monitor handles events when Navigator itself is focused.
@MainActor
final class HotkeyManager {
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private weak var coordinator: AppCoordinator?

    private var muteCombo: KeyCombo
    private var screenCombo: KeyCombo
    private var panelCombo: KeyCombo
    private var sessionCombo: KeyCombo

    /// When true, the local monitor passes all events through (for shortcut recording).
    var isRecordingShortcut = false

    init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
        self.muteCombo = KeyCombo.load(from: KeyCombo.muteToggleKey) ?? .defaultMuteToggle
        self.screenCombo = KeyCombo.load(from: KeyCombo.screenToggleKey) ?? .defaultScreenToggle
        self.panelCombo = KeyCombo.load(from: KeyCombo.panelToggleKey) ?? .defaultPanelToggle
        self.sessionCombo = KeyCombo.load(from: KeyCombo.sessionToggleKey) ?? .defaultSessionToggle
    }

    func start() {
        stop()

        // AIDEV-NOTE: addGlobalMonitorForEvents fires when another app is focused.
        // Silently does nothing if Accessibility permission is not granted.
        // Uses Task dispatch instead of MainActor.assumeIsolated since these callbacks
        // run on the main thread but aren't recognized as MainActor by Swift concurrency.
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let keyCode = event.keyCode
            let modifiers = event.modifierFlags
            Task { @MainActor in
                self?.handleKeyEvent(keyCode: keyCode, modifiers: modifiers)
            }
        }

        // AIDEV-NOTE: addLocalMonitorForEvents fires when Navigator is focused.
        // Cannot swallow events with async dispatch, so we check synchronously
        // using stored combos directly (no MainActor hop needed for pure value comparison).
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, !self.isRecordingShortcut else { return event }
            let mask: NSEvent.ModifierFlags = [.command, .option, .control, .shift]
            let eventMods = event.modifierFlags.intersection(mask)

            let muteMatch = event.keyCode == self.muteCombo.keyCode
                && eventMods == self.muteCombo.modifierFlags.intersection(mask)
            let screenMatch = event.keyCode == self.screenCombo.keyCode
                && eventMods == self.screenCombo.modifierFlags.intersection(mask)
            let panelMatch = event.keyCode == self.panelCombo.keyCode
                && eventMods == self.panelCombo.modifierFlags.intersection(mask)
            let sessionMatch = event.keyCode == self.sessionCombo.keyCode
                && eventMods == self.sessionCombo.modifierFlags.intersection(mask)

            if muteMatch || screenMatch || panelMatch || sessionMatch {
                let keyCode = event.keyCode
                let modifiers = event.modifierFlags
                Task { @MainActor in
                    self.handleKeyEvent(keyCode: keyCode, modifiers: modifiers)
                }
                return nil  // Swallow the event
            }
            return event
        }

        print("[Navi] Hotkeys registered: Pause=\(muteCombo.displayString), Screen=\(screenCombo.displayString), Panel=\(panelCombo.displayString), Session=\(sessionCombo.displayString)")
    }

    /// Re-read combos from UserDefaults and re-register monitors.
    func reload() {
        muteCombo = KeyCombo.load(from: KeyCombo.muteToggleKey) ?? .defaultMuteToggle
        screenCombo = KeyCombo.load(from: KeyCombo.screenToggleKey) ?? .defaultScreenToggle
        panelCombo = KeyCombo.load(from: KeyCombo.panelToggleKey) ?? .defaultPanelToggle
        sessionCombo = KeyCombo.load(from: KeyCombo.sessionToggleKey) ?? .defaultSessionToggle
        start()
    }

    func stop() {
        if let monitor = globalMonitor {
            NSEvent.removeMonitor(monitor)
            globalMonitor = nil
        }
        if let monitor = localMonitor {
            NSEvent.removeMonitor(monitor)
            localMonitor = nil
        }
    }

    // MARK: - Private

    /// Handle a key event by matching against stored combos and dispatching to coordinator.
    /// Called from Task { @MainActor } so it's safe to access coordinator.
    private func handleKeyEvent(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        guard let coordinator else { return }

        let mask: NSEvent.ModifierFlags = [.command, .option, .control, .shift]
        let eventMods = modifiers.intersection(mask)

        if keyCode == muteCombo.keyCode
            && eventMods == muteCombo.modifierFlags.intersection(mask) {
            Task { await coordinator.togglePause() }
            print("[Navi] Hotkey: pause toggled → \(coordinator.sessionState == .paused ? "paused" : "resumed")")
            return
        }

        if keyCode == screenCombo.keyCode
            && eventMods == screenCombo.modifierFlags.intersection(mask) {
            Task {
                await coordinator.toggleScreenShare()
            }
            print("[Navi] Hotkey: screen share toggled")
            return
        }

        if keyCode == panelCombo.keyCode
            && eventMods == panelCombo.modifierFlags.intersection(mask) {
            NotificationCenter.default.post(name: .naviTogglePanel, object: nil)
            print("[Navi] Hotkey: panel toggled")
            return
        }

        if keyCode == sessionCombo.keyCode
            && eventMods == sessionCombo.modifierFlags.intersection(mask) {
            Task {
                await coordinator.toggleSession()
            }
            print("[Navi] Hotkey: session toggled")
        }
    }
}
