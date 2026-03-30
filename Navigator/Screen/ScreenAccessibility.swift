import Foundation
import AppKit

/// Extracts text and metadata from the focused application via the macOS Accessibility API.
/// AIDEV-NOTE: Accessibility API returns exact source text from UI elements — no OCR errors.
/// Requires Accessibility permission (System Settings > Privacy > Accessibility).
/// Falls back gracefully when permission is not granted or app doesn't support AX.
enum ScreenAccessibility {

    /// Context extracted from the focused application.
    struct FocusedAppContext {
        /// Name of the focused application (e.g., "Xcode").
        let appName: String
        /// Title of the focused window (e.g., "AppCoordinator.swift — Navigator").
        let windowTitle: String?
        /// Text currently selected/highlighted by the user. Nil if no selection.
        let selectedText: String?
        /// Text content of the focused text field/editor. Nil if not available.
        let focusedText: String?
    }

    /// Throttle counter for AX error logging.
    private static var axErrorLogCount = 0

    /// Check if the app has Accessibility permission.
    static var isAuthorized: Bool {
        AXIsProcessTrusted()
    }

    /// Prompt the user for Accessibility permission if not already granted.
    /// Shows the system permission dialog.
    static func requestPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeRetainedValue(): true] as CFDictionary
        AXIsProcessTrustedWithOptions(options)
    }

    /// Extract context from the currently focused application.
    /// Returns nil if Accessibility is not authorized or the focused app can't be read.
    static func getFocusedAppContext() -> FocusedAppContext? {
        guard isAuthorized else { return nil }

        guard let frontApp = NSWorkspace.shared.frontmostApplication else { return nil }

        // AIDEV-NOTE: Skip our own app — when Navigator is frontmost (e.g., user
        // clicked the menu bar), the AX context is meaningless for screen sharing.
        if frontApp.bundleIdentifier == Bundle.main.bundleIdentifier { return nil }

        let appName = frontApp.localizedName ?? "Unknown"
        let pid = frontApp.processIdentifier

        let appRef = AXUIElementCreateApplication(pid)

        // Get focused window title
        let windowTitle = getWindowTitle(from: appRef)

        // AIDEV-NOTE: Try two paths to get the focused element:
        // 1. Per-app element (standard) — AXUIElementCreateApplication(pid)
        // 2. System-wide element (fallback) — AXUIElementCreateSystemWide()
        // Path 2 can bypass TCC/signing issues on macOS Tahoe beta where
        // per-app AX calls fail with -25204 despite AXIsProcessTrusted()==true.
        var focusedElement: CFTypeRef?
        var focusedResult = AXUIElementCopyAttributeValue(appRef, kAXFocusedUIElementAttribute as CFString, &focusedElement)

        // Fallback: try system-wide element if per-app fails
        if focusedResult != .success {
            let systemWide = AXUIElementCreateSystemWide()
            focusedResult = AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedElement)
        }

        var selectedText: String?
        var focusedText: String?

        if focusedResult == .success, let element = focusedElement {
            let axElement = element as! AXUIElement

            // Extract selected text
            selectedText = getStringAttribute(from: axElement, attribute: kAXSelectedTextAttribute)

            // Extract full text value of focused element (e.g., text editor content)
            // AIDEV-NOTE: Only grab focused text if it's reasonably sized.
            // Full editor buffers can be huge — we only want it for context, not to dump
            // entire files. The OCR handles full-screen text; AX handles precision extracts.
            let fullText = getStringAttribute(from: axElement, attribute: kAXValueAttribute)
            if let text = fullText, text.count <= 5000 {
                focusedText = text
            }
        } else if axErrorLogCount < 3 || axErrorLogCount % 50 == 0 {
            // AIDEV-NOTE: Throttled AX error logging to avoid console spam.
            // -25204 (cannotComplete) often means TCC permission mismatch with debug builds.
            axErrorLogCount += 1
            print("[ScreenAccessibility] kAXFocusedUIElement failed for \(appName): \(focusedResult.rawValue) (occurrence #\(axErrorLogCount))")
        } else {
            axErrorLogCount += 1
        }

        // Clean up empty strings
        let cleanSelected = selectedText?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanFocused = focusedText?.trimmingCharacters(in: .whitespacesAndNewlines)

        return FocusedAppContext(
            appName: appName,
            windowTitle: windowTitle,
            selectedText: cleanSelected?.isEmpty == true ? nil : cleanSelected,
            focusedText: cleanFocused?.isEmpty == true ? nil : cleanFocused
        )
    }

    // MARK: - Private Helpers

    private static func getWindowTitle(from appElement: AXUIElement) -> String? {
        var windowValue: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &windowValue)
        guard result == .success, let window = windowValue else {
            // AIDEV-NOTE: Some apps (Zed, some Electron apps) don't expose kAXFocusedWindow.
            // Try falling back to the first window in the window list.
            var windowList: CFTypeRef?
            let listResult = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowList)
            if listResult == .success, let windows = windowList as? [AXUIElement], let firstWindow = windows.first {
                return getStringAttribute(from: firstWindow, attribute: kAXTitleAttribute)
            }
            return nil
        }
        return getStringAttribute(from: window as! AXUIElement, attribute: kAXTitleAttribute)
    }

    private static func getStringAttribute(from element: AXUIElement, attribute: String) -> String? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard result == .success, let cfValue = value else { return nil }
        return cfValue as? String
    }
}
