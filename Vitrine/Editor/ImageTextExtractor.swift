import CoreGraphics
import Foundation
import Vision

/// Extracts text from a beautified image fully on-device via Vision's recognizer, so a
/// screenshot of code can be turned back into copyable
/// text without anything leaving the machine. The natural complement to Vitrine's
/// copyable-text sidecar: code → image already travels with its source; this covers
/// the reverse, image → code.
enum ImageTextExtractor {
    /// Recognizes the text in `cgImage`, top-to-bottom in reading order, joined with
    /// newlines. Returns an empty string when the image contains no legible text.
    /// Accurate mode (not fast): a code screenshot is dense, small type where the
    /// extra pass visibly pays for itself, and the user explicitly asked.
    ///
    /// Recognition uses Vision's async request API off the main actor. Cancellation
    /// is checked before recognition and before returning text to the editor.
    @concurrent
    nonisolated static func recognizeText(in cgImage: CGImage) async throws -> String {
        try await recognizeLines(in: cgImage).map(\.text).joined(separator: "\n")
    }

    /// Recognizes the text in `cgImage` as regions, each with the string Vision read
    /// and its bounding box — the input to `ImageSecretRedactor` for redacting secrets
    /// in a beautified image. Boxes are in Vision's space
    /// (normalized, origin bottom-left); the redactor flips them.
    ///
    /// `CGImage` is Sendable and the result carries no Vision objects across the
    /// concurrent hop. Boxes keep the same normalized bottom-left geometry.
    @concurrent
    nonisolated static func recognizeLines(
        in cgImage: CGImage
    ) async throws -> [ImageSecretRedactor.RecognizedLine] {
        try Task.checkCancellation()
        #if DEBUG
            if ManagedImageUITestFixture.isRequested(
                environment: ProcessInfo.processInfo.environment)
            {
                try await ManagedImageUITestFixture.waitForCancellation()
            }
        #endif
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false

        let observations = try await request.perform(on: cgImage)
        try Task.checkCancellation()
        return
            observations
            .sorted { $0.boundingBox.cgRect.minY > $1.boundingBox.cgRect.minY }
            .compactMap { observation in
                guard let text = observation.topCandidates(1).first?.string,
                    let box = Self.clampedNormalizedBox(observation.boundingBox.cgRect)
                else { return nil }
                return ImageSecretRedactor.RecognizedLine(text: text, boundingBox: box)
            }
    }

    /// Vision can report slightly negative or >1 normalized edges on text near the border;
    /// clamp to the unit square so downstream redactors never project outside the image.
    nonisolated static func clampedNormalizedBox(_ rect: CGRect) -> CGRect? {
        let clamped = rect.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !clamped.isNull, clamped.width > 0, clamped.height > 0 else { return nil }
        return clamped
    }
}
