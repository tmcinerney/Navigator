import Foundation
import Vision
import CoreGraphics

/// Extracts text from screen capture frames using Apple's Vision framework.
/// AIDEV-NOTE: VNRecognizeTextRequest runs ~50-200ms on Apple Silicon for a full screen.
/// Since frames are sent at most every 5-10 seconds, this is well within budget.
enum ScreenOCR {

    /// Maximum characters to return. A full screen of code can produce 2000+ words;
    /// truncating keeps token usage reasonable in Gemini's context window.
    static let maxCharacters = 3000

    /// Minimum confidence threshold for recognized text observations.
    /// Filters out low-confidence guesses that could feed incorrect text to the model.
    static let minimumConfidence: Float = 0.5

    /// Run OCR on a CGImage and return extracted text, ordered top-to-bottom.
    /// Returns nil if no text is recognized above the confidence threshold.
    static func extractText(from image: CGImage) async -> String? {
        await withCheckedContinuation { continuation in
            let request = VNRecognizeTextRequest { request, error in
                guard error == nil,
                      let observations = request.results as? [VNRecognizedTextObservation] else {
                    continuation.resume(returning: nil)
                    return
                }

                // Sort observations top-to-bottom (Vision uses bottom-left origin,
                // so higher y = higher on screen — sort descending)
                let sorted = observations.sorted { $0.boundingBox.origin.y > $1.boundingBox.origin.y }

                var lines: [String] = []
                var charCount = 0

                for observation in sorted {
                    guard observation.confidence >= minimumConfidence,
                          let candidate = observation.topCandidates(1).first else {
                        continue
                    }

                    let line = candidate.string
                    charCount += line.count + 1 // +1 for newline
                    if charCount > maxCharacters {
                        lines.append("[truncated]")
                        break
                    }
                    lines.append(line)
                }

                let result = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                continuation.resume(returning: result.isEmpty ? nil : result)
            }

            // AIDEV-NOTE: .accurate is slower but significantly better for code/terminal text
            // where every character matters. .fast misses punctuation and confuses similar chars.
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false // Don't "correct" code syntax

            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            do {
                try handler.perform([request])
            } catch {
                print("[ScreenOCR] Vision request failed: \(error)")
                continuation.resume(returning: nil)
            }
        }
    }
}
