import Foundation
import ScreenCaptureKit
import CoreGraphics
import AppKit

/// Manages screen capture via ScreenCaptureKit.
/// Captures frames at 1 FPS from a user-selected window or display,
/// buffers the latest frame locally, and provides it on demand as JPEG data.
@MainActor
@Observable
final class ScreenCapture: NSObject {

    // MARK: - State

    /// Whether screen capture is currently active.
    private(set) var isCapturing = false

    /// Description of what's being shared (e.g., "Terminal" or "Display 1").
    private(set) var shareDescription: String = ""

    /// The latest captured frame as JPEG data, ready to send.
    private(set) var latestFrame: Data?

    /// The latest captured frame as CGImage for OCR processing.
    /// AIDEV-NOTE: Stored alongside JPEG so OCR runs only at send time, not every capture.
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

    /// Screen sharing mode: "onDemand" or "auto" (change detection).
    var screenShareMode: String {
        get { UserDefaults.standard.string(forKey: "screenShareMode") ?? "onDemand" }
        set { UserDefaults.standard.set(newValue, forKey: "screenShareMode") }
    }

    /// Minimum seconds between auto-sends (only used in auto mode).
    var autoSendInterval: Double {
        get {
            let stored = UserDefaults.standard.double(forKey: "autoSendInterval")
            return stored > 0 ? stored : 5.0
        }
        set { UserDefaults.standard.set(newValue, forKey: "autoSendInterval") }
    }

    // MARK: - Auto-send Callback

    /// Called when change detection determines a frame should be sent (auto mode only).
    /// Set by AppCoordinator to wire up the sending logic.
    var onFrameReadyToSend: ((Data) -> Void)?

    // MARK: - Private

    private var stream: SCStream?
    private var streamOutput: StreamOutputHandler?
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

        // Try to identify what was selected by matching against available content
        shareDescription = await resolveDescription(for: filter)

        // Calculate aspect ratio from filter content dimensions
        let aspectRatio = await resolveAspectRatio(for: filter)

        try await configureAndStartStream(filter: filter, width: captureWidth, aspectRatio: aspectRatio)
    }

    /// Stop capturing and clean up.
    func stopCapturing() async {
        cleanupPicker()
        do {
            try await stream?.stopCapture()
        } catch {
            print("[ScreenCapture] Error stopping capture: \(error)")
        }
        streamOutput?.resetChangeDetection()
        stream = nil
        streamOutput = nil
        contentFilter = nil
        isCapturing = false
        shareDescription = ""
        latestFrame = nil
        latestCGImage = nil
    }

    /// Get the latest frame as JPEG data. Returns nil if no frame captured yet.
    func grabFrame() -> Data? {
        return latestFrame
    }

    /// Take a fresh screenshot using SCScreenshotManager with the existing content filter.
    /// AIDEV-NOTE: Bypasses SCStream entirely — takes a one-shot screenshot. This is the
    /// fallback for display capture mode where SCStream callbacks stop after the first frame.
    /// Updates latestFrame/latestCGImage as a side effect.
    func captureFreshFrame() async -> (Data, CGImage)? {
        guard let filter = contentFilter else { return nil }

        let config = SCStreamConfiguration()
        config.width = captureWidth
        // Use the same aspect ratio as the current capture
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

            // Update stored frame so OCR can use the fresh image
            latestFrame = jpegData
            latestCGImage = cgImage

            return (jpegData, cgImage)
        } catch {
            print("[ScreenCapture] Fresh capture failed: \(error)")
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

        // Check if a window's frame matches the filter's content rect
        let filterRect = filter.contentRect
        for window in content.windows where window.isOnScreen {
            if window.frame.equalTo(filterRect) {
                return window.title ?? window.owningApplication?.applicationName ?? "Window"
            }
        }

        // Check displays
        for display in content.displays {
            let displayRect = CGRect(x: 0, y: 0, width: display.width, height: display.height)
            if displayRect.size.equalTo(filterRect.size) {
                return "Display \(display.displayID)"
            }
        }

        return "Screen Share"
    }

    /// Extract aspect ratio from the filter's content dimensions.
    private func resolveAspectRatio(for filter: SCContentFilter) async -> CGFloat {
        let rect = filter.contentRect
        if rect.width > 0 && rect.height > 0 {
            return rect.height / rect.width
        }
        // Fallback: 16:9
        return 9.0 / 16.0
    }

    private func configureAndStartStream(filter: SCContentFilter, width: Int, aspectRatio: CGFloat) async throws {
        let config = SCStreamConfiguration()

        let height = max(Int(CGFloat(width) * aspectRatio), 1)

        config.width = width
        config.height = height

        // 1 FPS — we buffer frames locally and send on demand
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)

        // Don't capture audio via screen capture (we have our own mic pipeline)
        config.capturesAudio = false
        config.showsCursor = true

        // Queue depth of 1 — we only need the latest frame
        config.queueDepth = 1

        let outputHandler = StreamOutputHandler(
            onFrame: { [weak self] jpegData, cgImage in
                Task { @MainActor in
                    self?.latestFrame = jpegData
                    self?.latestCGImage = cgImage
                }
            },
            onSignificantChange: { [weak self] jpegData, cgImage in
                Task { @MainActor in
                    self?.onFrameReadyToSend?(jpegData)
                }
            }
        )
        self.streamOutput = outputHandler
        self.contentFilter = filter

        let captureStream = SCStream(filter: filter, configuration: config, delegate: nil)
        try captureStream.addStreamOutput(outputHandler, type: .screen, sampleHandlerQueue: .global(qos: .userInteractive))
        try await captureStream.startCapture()

        self.stream = captureStream
        self.isCapturing = true

        print("[ScreenCapture] Started capturing: \(shareDescription) at \(width)x\(height)")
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

// MARK: - Stream Output Handler

/// Receives CMSampleBuffers from ScreenCaptureKit and converts to JPEG.
/// AIDEV-NOTE: Also handles change detection for auto-send mode. Compares JPEG data
/// size between frames — if the size difference exceeds the sensitivity threshold
/// and the throttle interval has elapsed, calls onSignificantChange with the frame data.
/// JPEG size comparison is cheap (no pixel access) and catches all meaningful changes
/// (new window, scrolling, typing) while ignoring insignificant ones (cursor blink).
private class StreamOutputHandler: NSObject, SCStreamOutput {

    private let onFrame: (Data, CGImage) -> Void
    private let onSignificantChange: ((Data, CGImage) -> Void)?

    // Change detection state — throttle only, detection uses dirtyRects
    private var lastSendTime: CFAbsoluteTime = 0
    private var isFirstFrame = true
    private var frameCount = 0
    private var lastLogTime: CFAbsoluteTime = 0

    init(onFrame: @escaping (Data, CGImage) -> Void, onSignificantChange: ((Data, CGImage) -> Void)? = nil) {
        self.onFrame = onFrame
        self.onSignificantChange = onSignificantChange
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen else { return }

        frameCount += 1

        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let info = attachments.first else {
            print("[ScreenCapture] Frame #\(frameCount): no attachments")
            return
        }

        // Check frame status — log non-complete frames instead of silently dropping
        if let statusRaw = info[.status] as? Int,
           let status = SCFrameStatus(rawValue: statusRaw) {
            if status != .complete {
                // AIDEV-NOTE: Log non-complete frame status for diagnostics. Display captures
                // may produce .idle or .blank frames that were previously silently dropped.
                let now = CFAbsoluteTimeGetCurrent()
                if now - lastLogTime >= 10 {
                    print("[ScreenCapture] Frame #\(frameCount): status=\(statusRaw) (not complete), skipping")
                    lastLogTime = now
                }
                return
            }
        }

        let hasChanges: Bool
        if let dirtyRects = info[.dirtyRects] as? [NSDictionary] {
            hasChanges = !dirtyRects.isEmpty
        } else {
            hasChanges = true // No dirtyRects key = assume changed
        }

        guard let imageBuffer = sampleBuffer.imageBuffer else {
            print("[ScreenCapture] Frame #\(frameCount): no imageBuffer")
            return
        }

        let ciImage = CIImage(cvImageBuffer: imageBuffer)
        let context = CIContext()
        guard let cgImage = context.createCGImage(ciImage, from: ciImage.extent) else {
            print("[ScreenCapture] Frame #\(frameCount): failed to create CGImage")
            return
        }

        // Read JPEG quality from UserDefaults (can change between frames via settings)
        let quality = UserDefaults.standard.double(forKey: "jpegQuality")
        let jpegQuality = quality > 0 ? CGFloat(quality) : 0.8

        // Convert CGImage to JPEG Data
        let bitmapRep = NSBitmapImageRep(cgImage: cgImage)
        guard let jpegData = bitmapRep.representation(
            using: .jpeg,
            properties: [.compressionFactor: jpegQuality]
        ) else { return }

        // Periodic diagnostics — log every 10s so we know frames are arriving
        let now = CFAbsoluteTimeGetCurrent()
        if now - lastLogTime >= 10 {
            let sizeKB = jpegData.count / 1024
            print("[ScreenCapture] Frame #\(frameCount): \(sizeKB)KB, changes=\(hasChanges), size=\(cgImage.width)x\(cgImage.height)")
            lastLogTime = now
        }

        // Always update the latest frame (for on-demand grabFrame())
        onFrame(jpegData, cgImage)

        // Change detection for auto-send mode (only when screen actually changed)
        if let onChange = onSignificantChange, hasChanges || isFirstFrame {
            let mode = UserDefaults.standard.string(forKey: "screenShareMode") ?? "onDemand"
            guard mode == "auto" else { return }

            let interval = UserDefaults.standard.double(forKey: "autoSendInterval")
            let minInterval = interval > 0 ? interval : 5.0
            let elapsed = now - lastSendTime

            if isFirstFrame || elapsed >= minInterval {
                lastSendTime = now
                isFirstFrame = false
                print("[ScreenCapture] Change detected, triggering auto-send (elapsed: \(String(format: "%.1f", elapsed))s)")
                onChange(jpegData, cgImage)
            } else {
                print("[ScreenCapture] Change detected but throttled (\(String(format: "%.1f", elapsed))s < \(String(format: "%.0f", minInterval))s)")
            }
        }
    }

    /// Reset change detection state (e.g., when stopping capture).
    func resetChangeDetection() {
        lastSendTime = 0
        isFirstFrame = true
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
