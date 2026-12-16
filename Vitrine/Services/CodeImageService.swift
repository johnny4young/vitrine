import AppKit
import OSLog
import UniformTypeIdentifiers
import VitrineDomain
import VitrineRendering

/// Provides the macOS Services menu action "Render Code Image with Vitrine".
///
/// When the user selects code text in any app that vends a selection to Services
/// (TextEdit, Xcode, Notes, the browser, …) and picks this service, macOS hands the
/// selected text in on a pasteboard; this provider renders it through the
/// **unchanged** app render path and writes the resulting PNG back onto the same
/// pasteboard, so the host app receives an image it can paste or drop.
///
/// The service reuses `SnapshotRenderService` and the user's live style exactly like
/// the App Intents and quick capture, so it produces an identical image and inherits
/// the app's privacy/sandbox posture — fully local, no network, nothing written to
/// disk. The selected text is detected for language the same way quick capture is.
///
/// Registration (`NSApp.servicesProvider`, send/return types) and the matching
/// `NSServices` Info.plist declaration live in `ServiceRegistration` and the app's
/// Info.plist; this type is only the provider object the runtime calls.
final class CodeImageService: NSObject {
    /// The graph that supplies the automation entitlement and the exported user style.
    /// Retaining it here keeps the gate and the render request on the same dependencies.
    let environment: AppEnvironment

    init(environment: AppEnvironment) {
        self.environment = environment
        super.init()
    }

    /// The result of handling a Services request, so the logic is testable without the
    /// runtime's out-pointer: either the image was placed on the pasteboard, or it
    /// failed with a user-facing message to show in the Services error sheet.
    enum Outcome: Equatable {
        /// The rendered image was written onto the pasteboard for the host app.
        case rendered
        /// Nothing was rendered; the associated string is shown to the user.
        case failed(message: String)
    }

    /// The Services entry point named by the Info.plist `NSMessage` (`renderCodeImage`).
    ///
    /// The runtime calls this selector with the incoming `NSPasteboard` (carrying the
    /// selected text), an unused `userData` string, and an out-pointer for an error
    /// message string. This is a thin adapter over the testable `process(pasteboard:)`
    /// core: it runs the logic and, only on failure, writes the message to the
    /// out-pointer.
    ///
    /// The Objective-C selector is pinned to `renderCodeImage:userData:error:`, the
    /// shape AppKit invokes from the Info.plist `NSMessage` (`renderCodeImage`),
    /// regardless of the Swift argument label. The final argument is the classic
    /// Services error *message* out-pointer (an `NSString *`), not an `NSError` —
    /// assigning it shows the string to the user.
    @objc(renderCodeImage:userData:error:)
    func renderCodeImage(
        _ pasteboard: NSPasteboard,
        userData: String?,
        errorMessage: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        if case .failed(let message) = process(pasteboard: pasteboard) {
            errorMessage.pointee = message as NSString
        }
    }

    /// Renders the pasteboard's selected text and, on success, writes the image back
    /// onto the same pasteboard. The operation uses only the pasteboard and the retained
    /// environment, returning an `Outcome` instead of mutating an out-pointer so it is
    /// unit-testable without unsafe pointer handling or global-store overrides.
    ///
    /// The selected text is read, language-detected the same way quick capture does,
    /// and rendered from the user's live style. Failures (no selection, render error,
    /// could-not-write) return `.failed` with a clear message; success returns
    /// `.rendered` after both an `NSImage` (for image wells) and explicit PNG bytes
    /// (for apps that read raw PNG) are placed on the pasteboard.
    @discardableResult
    func process(pasteboard: NSPasteboard) -> Outcome {
        // Automation requires PRO: the Services menu is an automation surface,
        // so a free build reports the PRO requirement and renders nothing.
        guard environment.entitlements.isUnlocked(.automation) else {
            Log.capture.info("Services: automation locked by the PRO gate")
            return .failed(message: ProFeature.automation.paywallBlurb)
        }
        // Read the selected text the host app placed on the pasteboard. Both modern
        // (`.string`) and any plain-text representation are covered by `.string`.
        guard let text = pasteboard.string(forType: .string),
            !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            Log.capture.info("Services: no selected text to render")
            return .failed(
                message: String(localized: "Select some code first, then run the service."))
        }

        let request = makeRenderRequest(for: text)
        let themeResolver = environment.customThemes.theme(withID:)
        let preflight = ExportPreflight(
            request.makeConfig(themeResolver: themeResolver), payload: .image)
        if !preflight.isClean {
            Log.capture.info("Services: preflight blocked sensitive selection")
            let advice = String(
                localized: "Open the selection in Vitrine to redact or export it.")
            return .failed(
                message: RenderCodeImageIntent.preflightDetectedSentence(for: preflight) + " "
                    + advice)
        }

        let cgImage: CGImage
        do {
            cgImage = try SnapshotRenderService.renderCGImage(
                request, themeResolver: themeResolver)
        } catch let renderError as SnapshotRenderService.RenderError {
            Log.capture.error("Services render failed")
            return .failed(message: "\(renderError)")
        } catch {
            Log.capture.error("Services render failed (unexpected)")
            return .failed(
                message: String(localized: "Vitrine could not render an image from that code."))
        }

        // Hand the image back on the same pasteboard as one item: the `NSImage`
        // representations (for image wells) plus explicit PNG bytes for apps that read
        // raw PNG. The bytes go through the color-managed ImageIO path
        // (`ExportManager.pngData`), which keeps the exporter's sRGB tagging.
        let image = NSImage(
            cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        let item = ClipboardWriter.item(from: image, for: pasteboard)
        if let png = ExportManager.pngData(from: cgImage) { item.setData(png, forType: .png) }
        let wroteImage = ClipboardWriter.write(
            [item], concealed: environment.appSettings.outputBehavior.concealClipboard,
            to: pasteboard)

        guard wroteImage else {
            Log.capture.error("Services could not place the rendered image on the pasteboard")
            return .failed(
                message: String(localized: "Vitrine rendered the image but could not return it."))
        }
        Log.capture.notice("Services rendered a code image onto the pasteboard")
        return .rendered
    }

    /// Resolves selected text against the retained graph before it reaches the shared
    /// render shell. Keeping this step explicit makes language detection and exported
    /// style resolution independently testable from the pasteboard write.
    func makeRenderRequest(for text: String) -> SnapshotRenderRequest {
        let interpreted = LanguageDetector.interpret(text)
        let settings = environment.appSettings
        // The user's Export settings (scale, profile, destination size) apply here as
        // they do to quick capture, so both produce the same image.
        return SnapshotRenderRequest(
            code: interpreted.code,
            language: interpreted.language,
            scale: settings.effectiveExportScale,
            profile: settings.export.colorProfile,
            fixedSizeOverride: settings.effectiveFixedSize,
            // `exportConfig`, not `config`, so a PRO user's enabled Brand Kit watermark
            // marks the Services output too. Free/disabled → no watermark.
            baseStyle: settings.exportConfig)
    }
}
