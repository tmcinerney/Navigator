import Foundation
import ScreenCaptureKit
import CoreGraphics
import AppKit

/// Manages screen capture via ScreenCaptureKit.
/// Captures frames at 1 FPS from a selected window or display,
/// buffers the latest frame locally, and provides it on demand as JPEG data.
@MainActor
@Observable
final class ScreenCapture: NSObject {

    // MARK: - State

    /// Whether screen capture is currently active.
    private(set) var isCapturing = false

    /// Description of what's being shared (e.g., "Terminal" or "Built-in Display").
    private(set) var shareDescription: String = ""

    /// The latest captured frame as JPEG data, ready to send.
    private(set) var latestFrame: Data?

    // MARK: - Configuration

    /// Capture resolution. Width in pixels — height is calculated from aspect ratio.
    var captureWidth: Int {
        get { UserDefaults.standard.integer(forKey: "captureWidth").clamped(to: 640...3840, default: 1280) }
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

    private var stream: SCStream?
    private var streamOutput: StreamOutputHandler?
    private var contentFilter: SCContentFilter?

    // MARK: - Public API

    /// Show the native macOS screen/window picker and start capturing.
    func startWithPicker() async throws {
        // Fetch available content
        let content = try await SCShareableContent.excludingDesktopWindows(
            false,
            onScreenWindowsOnly: true
        )

        // AIDEV-NOTE: SCContentSharingPicker uses a delegate pattern. For MVP we use
        // programmatic selection: share the frontmost non-Navigator window. The native
        // picker can be wired up later via SCContentSharingPickerObserver.
        let picker = SCContentSharingPicker.shared
        picker.isActive = true

        // Programmatic fallback: share the frontmost non-Navigator window
        if let window = content.windows.first(where: {
            $0.owningApplication?.bundleIdentifier != Bundle.main.bundleIdentifier
                && $0.isOnScreen
                && $0.frame.width > 100
                && $0.frame.height > 100
        }) {
            try await startCapturing(window: window)
        } else if let display = content.displays.first {
            // Fallback to primary display
            try await startCapturing(display: display, excludingApps: content.applications)
        } else {
            throw ScreenCaptureError.noContentAvailable
        }
    }

    /// Start capturing a specific window.
    func startCapturing(window: SCWindow) async throws {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        shareDescription = window.title ?? window.owningApplication?.applicationName ?? "Window"
        // AIDEV-NOTE: Calculate aspect ratio from SCWindow.frame since
        // SCShareableContent.info(for:) may not be available in all SDK versions.
        let aspectRatio = window.frame.height / window.frame.width
        try await configureAndStartStream(filter: filter, width: captureWidth, aspectRatio: aspectRatio)
    }

    /// Start capturing a display, excluding Navigator's own window.
    func startCapturing(display: SCDisplay, excludingApps: [SCRunningApplication]) async throws {
        let excludedApps = excludingApps.filter {
            $0.bundleIdentifier == Bundle.main.bundleIdentifier
        }
        let filter = SCContentFilter(
            display: display,
            excludingApplications: excludedApps,
            exceptingWindows: []
        )
        shareDescription = "Display \(display.displayID)"
        // Calculate aspect ratio from display dimensions
        let aspectRatio = CGFloat(display.height) / CGFloat(display.width)
        try await configureAndStartStream(filter: filter, width: captureWidth, aspectRatio: aspectRatio)
    }

    /// Stop capturing.
    func stopCapturing() async {
        do {
            try await stream?.stopCapture()
        } catch {
            print("[ScreenCapture] Error stopping capture: \(error)")
        }
        stream = nil
        streamOutput = nil
        contentFilter = nil
        isCapturing = false
        shareDescription = ""
        latestFrame = nil
    }

    /// Get the latest frame as JPEG data. Returns nil if no frame captured yet.
    func grabFrame() -> Data? {
        return latestFrame
    }

    // MARK: - Private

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

        let outputHandler = StreamOutputHandler { [weak self] jpegData in
            Task { @MainActor in
                self?.latestFrame = jpegData
            }
        }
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

// MARK: - Stream Output Handler

/// Receives CMSampleBuffers from ScreenCaptureKit and converts to JPEG.
private class StreamOutputHandler: NSObject, SCStreamOutput {

    private let jpegQuality: CGFloat
    private let onFrame: (Data) -> Void

    init(jpegQuality: CGFloat = 0.8, onFrame: @escaping (Data) -> Void) {
        self.jpegQuality = UserDefaults.standard.double(forKey: "jpegQuality") > 0
            ? CGFloat(UserDefaults.standard.double(forKey: "jpegQuality"))
            : 0.8
        self.onFrame = onFrame
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen else { return }
        guard let imageBuffer = sampleBuffer.imageBuffer else { return }

        let ciImage = CIImage(cvImageBuffer: imageBuffer)
        let context = CIContext()
        guard let cgImage = context.createCGImage(ciImage, from: ciImage.extent) else { return }

        // Convert CGImage to JPEG Data
        let bitmapRep = NSBitmapImageRep(cgImage: cgImage)
        guard let jpegData = bitmapRep.representation(
            using: .jpeg,
            properties: [.compressionFactor: jpegQuality]
        ) else { return }

        onFrame(jpegData)
    }
}

// MARK: - Error

enum ScreenCaptureError: LocalizedError {
    case noContentAvailable

    var errorDescription: String? {
        switch self {
        case .noContentAvailable:
            return "No windows or displays available to capture"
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
