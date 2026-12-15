import AppIntents
import Foundation
import OSLog
import UniformTypeIdentifiers
import VitrineDomain
import VitrineRendering

/// A Shortcuts action that renders code text to an image.
///
/// This is the headline automation surface: it takes a snippet of code plus optional
/// presentation choices and returns the rendered image as a file the next Shortcut
/// action can save, share, or set as clipboard. It runs the **unchanged** app render
/// path through `SnapshotRenderService`, so its output is identical to what the
/// editor and the `vitrine` CLI produce for the same inputs, and it inherits the
/// app's privacy/sandbox posture — fully local, no network, nothing written to disk
/// by the action itself (the file lives in the Shortcuts-managed transfer location).
///
/// Parameter names are deliberately plain and task-oriented ("Code", "Language",
/// "Theme", "Destination", "Format", "Transparent Background", "Resolution",
/// "Redact Secrets", "Allow Sensitive Export") so the
/// action reads as a sentence in the Shortcuts editor and returns useful output
/// (contract "clear parameter names and return useful output").
struct RenderCodeImageIntent: AppIntent {
    static let title: LocalizedStringResource = "Render Code to Image"

    static let description = IntentDescription(
        "Turns a snippet of code into a polished image using your Vitrine style. The language is detected automatically unless you choose one. Rendering is fully local — nothing leaves your Mac.",
        categoryName: "Rendering"
    )

    /// A render needs AppKit on the main actor and never shows UI, so it runs in the
    /// app process without bringing a window forward.
    static let openAppWhenRun = false
    static let isDiscoverable = true

    @Parameter(
        title: "Code",
        description: "The code text to render.",
        inputOptions: String.IntentInputOptions(
            keyboardType: .default, capitalizationType: .none, multiline: true,
            autocorrect: false, smartQuotes: false, smartDashes: false))
    var code: String

    @Parameter(
        title: "Language",
        description: "The programming language, or Automatic to detect it.",
        default: .automatic)
    var language: SnapshotLanguageAppEnum

    @Parameter(
        title: "Theme",
        description: "The syntax theme, or Default to keep your current one.",
        default: .default)
    var theme: SnapshotThemeAppEnum

    @Parameter(
        title: "Destination",
        description: "A size/style preset for where the image will be posted.",
        // Qualify the enum case: a bare `.none` would bind to `Optional.none` here.
        default: SnapshotPresetAppEnum.none)
    var destination: SnapshotPresetAppEnum

    @Parameter(
        title: "Format",
        description: "Output image format.",
        default: .png)
    var format: SnapshotFormatAppEnum

    @Parameter(
        title: "Transparent Background",
        description: "Render a real transparent background instead of a backdrop.",
        default: false)
    var transparentBackground: Bool

    @Parameter(
        title: "Resolution",
        description: "Export resolution multiplier (1, 2, or 3). Leave empty for the default.",
        inclusiveRange: (1, 3))
    var resolution: Int?

    @Parameter(
        title: "Redact Secrets",
        description: "Cover lines with detected secrets or personal data before rendering.",
        default: false)
    var redactSecrets: Bool

    @Parameter(
        title: "Allow Sensitive Export",
        description: "Render even when detected secrets or personal data are not redacted.",
        default: false)
    var allowSensitiveExport: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Render \(\.$code) as a \(\.$format) image") {
            \.$language
            \.$theme
            \.$destination
            \.$transparentBackground
            \.$resolution
            \.$redactSecrets
            \.$allowSensitiveExport
        }
    }

    /// Renders the code and returns the image as a file result, so the next action in
    /// the Shortcut receives a real image it can save, share, or copy.
    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        // App Intents are instantiated by the system, so this framework adapter binds
        // once to the app-wide graph and keeps every dependency for the operation on it.
        let file = try await perform(in: AppEnvironment.shared)
        return .result(value: file)
    }

    /// Refreshes the live entitlement before checking `.automation` so a cold-launched
    /// Mac App Store Shortcut does not act on a stale cached `isPro` flag.
    @MainActor
    func perform(in environment: AppEnvironment) async throws -> IntentFile {
        await environment.entitlements.refresh()
        return try execute(in: environment)
    }

    @MainActor
    func execute(in environment: AppEnvironment) throws -> IntentFile {
        // Automation requires PRO: fail with a clear Shortcuts message before
        // building or rendering anything.
        guard environment.entitlements.isUnlocked(.automation) else {
            throw IntentRenderError(message: ProFeature.automation.paywallBlurb)
        }
        let request = SnapshotRenderRequest(
            code: code,
            language: language.language,
            themeID: theme.themeID,
            presetID: destination.presetID,
            scale: resolution,
            format: format.format,
            // The picker forces a deliberate sRGB output for automation; the
            // advanced P3 profile stays an in-app choice.
            profile: .sRGB,
            transparent: transparentBackground,
            redactSecrets: redactSecrets,
            // Start from the user's live style so the action honors their saved look
            // unless a parameter overrides it — and from `exportConfig`, so a PRO user's
            // enabled Brand Kit watermark marks the Shortcuts output too, exactly
            // as it does an editor or quick-capture export. Free/disabled → no watermark.
            baseStyle: environment.appSettings.exportConfig)

        guard request.hasRenderableCode else {
            throw IntentRenderError(message: "\(SnapshotRenderService.RenderError.emptyCode)")
        }

        let themeResolver = environment.customThemes.theme(withID:)
        let config = request.makeConfig(themeResolver: themeResolver)
        let preflight = ExportPreflight(
            config, payload: .file(format: request.format, altText: config.altText))
        if !preflight.isClean, !allowSensitiveExport {
            throw IntentRenderError(message: Self.preflightErrorMessage(for: preflight))
        }

        let data: Data
        do {
            data = try SnapshotRenderService.renderData(request, themeResolver: themeResolver)
        } catch let error as SnapshotRenderService.RenderError {
            // Surface a clear, user-facing reason in the Shortcuts error sheet.
            throw IntentRenderError(message: "\(error)")
        }

        let file = IntentFile(
            data: data,
            filename: "vitrine.\(format.format.rawValue)",
            type: format.format == .pdf ? .pdf : .png)
        Log.export.notice(
            "Render Code to Image intent produced a \(format.format.rawValue, privacy: .public)")
        return file
    }

    /// Names flagged locations and rule kinds without ever echoing the matched text.
    @MainActor
    static func preflightDetectedSentence(for report: ExportPreflight) -> String {
        let rows = ExportPreflightPrompt.rows(for: report)
        let maxListed = 5
        var parts = rows.prefix(maxListed).map { "\($0.place) (\($0.kind))" }
        if rows.count > maxListed {
            let remaining = rows.count - maxListed
            parts.append(String(format: String(localized: "+%lld more"), Int64(remaining)))
        }
        let summary = parts.joined(separator: ", ")
        let detected =
            report.includesPersonalData
            ? String(localized: "Possible secrets or personal data detected (%@).")
            : String(localized: "Possible secrets detected (%@).")
        return String(format: detected, summary)
    }

    /// Names flagged locations and rule kinds without ever echoing the matched text.
    @MainActor
    static func preflightErrorMessage(for report: ExportPreflight) -> String {
        let rows = ExportPreflightPrompt.rows(for: report)
        let allRedactable = rows.allSatisfy(\.isRedactable)
        let advice =
            if allRedactable {
                String(
                    localized:
                        "Enable Redact Secrets to cover flagged lines, or enable Allow Sensitive Export to render anyway."
                )
            } else if report.redactableLines.isEmpty {
                String(localized: "Enable Allow Sensitive Export to render anyway.")
            } else {
                String(
                    localized:
                        "Enable Redact Secrets to cover flagged lines, and Allow Sensitive Export to render the rest."
                )
            }
        return preflightDetectedSentence(for: report) + " " + advice
    }
}

/// A small, localized error type for the automation surfaces, so a render failure
/// reads as a sentence in the Shortcuts error sheet rather than a generic failure.
/// It is a concrete type thrown directly from `perform()`.
struct IntentRenderError: Error, CustomLocalizedStringResourceConvertible {
    let message: String

    var localizedStringResource: LocalizedStringResource { "\(message)" }
}
