import Foundation
import Vision
import CoreGraphics

/// Extracts text from screen capture frames using Apple's Vision framework.
/// AIDEV-NOTE: VNRecognizeTextRequest runs ~50-200ms on Apple Silicon for a full screen.
/// Since frames are sent at most every 5-10 seconds, this is well within budget.
enum ScreenOCR {

    /// Maximum characters to return. A full screen of code can produce 2000+ words;
    /// truncating keeps token usage reasonable in Gemini's context window.
    nonisolated static let maxCharacters = 3000

    /// Minimum confidence threshold for recognized text observations.
    /// Filters out low-confidence guesses that could feed incorrect text to the model.
    nonisolated static let minimumConfidence: Float = 0.5

    /// Run OCR on a CGImage and return extracted text, ordered top-to-bottom.
    /// Returns nil if no text is recognized above the confidence threshold.
    static func extractText(from image: CGImage) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = false

                do {
                    try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
                } catch {
                    print("[ScreenOCR] Vision request failed: \(error)")
                    continuation.resume(returning: nil)
                    return
                }

                let observations = request.results ?? []
                let sorted = observations.sorted {
                    if $0.boundingBox.midY == $1.boundingBox.midY {
                        return $0.boundingBox.minX < $1.boundingBox.minX
                    }
                    return $0.boundingBox.midY > $1.boundingBox.midY
                }
                var lines: [String] = []
                var charCount = 0
                for observation in sorted {
                    guard let candidate = observation.topCandidates(1).first,
                          candidate.confidence >= minimumConfidence else { continue }
                    let line = candidate.string
                    charCount += line.count + 1
                    if charCount > maxCharacters {
                        lines.append("[truncated]")
                        break
                    }
                    lines.append(line)
                }
                let result = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                continuation.resume(returning: result.isEmpty ? nil : result)
            }
        }
    }
}
