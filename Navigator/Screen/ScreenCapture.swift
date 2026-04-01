import Foundation
import ScreenCaptureKit
import CoreGraphics
import AppKit

/// Manages screen capture via ScreenCaptureKit.
/// AIDEV-NOTE: Uses SCContentSharingPicker for window/display selection and
/// SCScreenshotManager for one-shot captures. SCStream was removed because its
/// callbacks stop after the first frame for display capture mode. The auto capture
/// loop in AppCoordinator drives periodic captures via captureFreshFrame().
@MainActor
@Observable
final class ScreenCapture: NSObject {

    // MARK: - State

    /// Whether screen capture is currently active.
    private(set) var isCapturing = false

    /// Description of what's being shared (e.g., "Terminal" or "Display 1").
    private(set) var shareDescription: String = ""

    /// The latest captured frame as JPEG data.
    private(set) var latestFrame: Data?

    /// The latest captured frame as CGImage for OCR processing.
    private(set) var latestCGImage: CGImage?

    // MARK: - Configuration

    /// Capture resolution. Width in pixels — height is calculated from aspect ratio.
    var captureWidth: Int {
        get { UserDefaults.standard.integer(forKey: "captureWidth").clamped(to: 640...3840, default: 768) }
        set { UserDefaults.standard.set(newValue, forKey: "captureWidth") }
    }

    /// JPEG compression quality (0.0–1.0).
    var jpegQuality: CGFloat {
        get {
            let stored = UserDefaults.standard.double(forKey: "jpegQuality")
            return stored > 0 ? CGFloat(stored) : 0.8
        }
        set { UserDefaults.standard.set(Double(newValue), forKey: "jpegQuality") }
    }

    // MARK: - Private

    private var contentFilter: SCContentFilter?
    private var pickerObserver: PickerObserver?

    // MARK: - Public API

    /// Show the native macOS screen/window picker and start capturing the selection.
    /// AIDEV-NOTE: Uses SCContentSharingPicker — the same system picker as Zoom/FaceTime.
    /// A separate PickerObserver class bridges the delegate callbacks into async/await
    /// via CheckedContinuation, avoiding @MainActor isolation conflicts.
    func startWithPicker() async throws {
        let picker = SCContentSharingPicker.shared
        picker.isActive = true

        // Configure picker: allow single window or full display, exclude our own app
        var config = SCContentSharingPickerConfiguration()
        config.allowedPickerModes = [.singleWindow, .singleDisplay]
        config.excludedBundleIDs = [Bundle.main.bundleIdentifier].compactMap { $0 }
        picker.defaultConfiguration = config

        // Create observer to bridge delegate → continuation
        let observer = PickerObserver()
        self.pickerObserver = observer

        let filter: SCContentFilter
        do {
            filter = try await withCheckedThrowingContinuation { continuation in
                observer.continuation = continuation
                picker.add(observer)
                picker.present()
            }
        } catch {
            cleanupPicker()
            throw error
        }

        self.contentFilter = filter

        // Try to identify what was selected by matching against available content
        shareDescription = await resolveDescription(for: filter)
        isCapturing = true

        print("[ScreenCapture] Started capturing: \(shareDescription)")
    }

    /// Stop capturing and clean up.
    func stopCapturing() async {
        cleanupPicker()
        contentFilter = nil
        isCapturing = false
        shareDescription = ""
        latestFrame = nil
        latestCGImage = nil
    }

    /// Take a fresh screenshot using SCScreenshotManager with the stored content filter.
    /// AIDEV-NOTE: This is the sole capture mechanism. Called by the auto capture loop
    /// (periodic) and the on-demand sendScreenFrame path (explicit user request).
    func captureFreshFrame() async -> (Data, CGImage)? {
        guard let filter = contentFilter else { return nil }

        let config = SCStreamConfiguration()
        config.width = captureWidth
        let rect = filter.contentRect
        let aspectRatio = (rect.width > 0 && rect.height > 0) ? rect.height / rect.width : 9.0 / 16.0
        config.height = max(Int(CGFloat(captureWidth) * aspectRatio), 1)

        do {
            let cgImage = try await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: config
            )

            let bitmapRep = NSBitmapImageRep(cgImage: cgImage)
            guard let jpegData = bitmapRep.representation(
                using: .jpeg,
                properties: [.compressionFactor: jpegQuality]
            ) else { return nil }

            latestFrame = jpegData
            latestCGImage = cgImage

            return (jpegData, cgImage)
        } catch {
            print("[ScreenCapture] Capture failed: \(error)")
            return nil
        }
    }

    // MARK: - Private

    private func cleanupPicker() {
        if let observer = pickerObserver {
            SCContentSharingPicker.shared.remove(observer)
            pickerObserver = nil
        }
        SCContentSharingPicker.shared.isActive = false
    }

    /// Try to determine a human-readable description of what's being captured
    /// by matching the filter's content rect against known windows/displays.
    private func resolveDescription(for filter: SCContentFilter) async -> String {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(
            false, onScreenWindowsOnly: true
        ) else {
            return "Screen Share"
        }

        let filterRect = filter.contentRect
        for window in content.windows where window.isOnScreen {
            if window.frame.equalTo(filterRect) {
                return window.title ?? window.owningApplication?.applicationName ?? "Window"
            }
        }

        for display in content.displays {
            let displayRect = CGRect(x: 0, y: 0, width: display.width, height: display.height)
            if displayRect.size.equalTo(filterRect.size) {
                return "Display \(display.displayID)"
            }
        }

        return "Screen Share"
    }
}

// MARK: - Picker Observer

/// Bridges SCContentSharingPickerObserver delegate callbacks into a CheckedContinuation.
/// AIDEV-NOTE: Uses nonisolated(unsafe) for the continuation because the access pattern is
/// safe: set once on main thread before picker.present(), consumed exactly once by whichever
/// delegate callback fires first. Methods are nonisolated because the picker may call them
/// from a background thread (MainActor.assumeIsolated would crash in that case).
private class PickerObserver: NSObject, SCContentSharingPickerObserver {
    nonisolated(unsafe) var continuation: CheckedContinuation<SCContentFilter, Error>?

    nonisolated func contentSharingPicker(
        _ picker: SCContentSharingPicker,
        didUpdateWith filter: SCContentFilter,
        for stream: SCStream?
    ) {
        continuation?.resume(returning: filter)
        continuation = nil
    }

    nonisolated func contentSharingPicker(
        _ picker: SCContentSharingPicker,
        didCancelFor stream: SCStream?
    ) {
        continuation?.resume(throwing: ScreenCaptureError.cancelled)
        continuation = nil
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: any Error) {
        continuation?.resume(throwing: error)
        continuation = nil
    }
}

// MARK: - Error

enum ScreenCaptureError: LocalizedError {
    case noContentAvailable
    case cancelled

    var errorDescription: String? {
        switch self {
        case .noContentAvailable:
            return "No windows or displays available to capture"
        case .cancelled:
            return "Screen sharing was cancelled"
        }
    }
}

// MARK: - Int Extension

private extension Int {
    func clamped(to range: ClosedRange<Int>, default defaultValue: Int) -> Int {
        if self == 0 { return defaultValue }
        return Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
