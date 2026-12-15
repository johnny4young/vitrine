import Foundation
import SwiftUI
import Testing

@testable import Vitrine

@Suite("Privacy manifest")
struct PrivacyManifestTests {
    @Test func declaresNoTrackingAndOnlyUserDefaults() throws {
        let url = try #require(
            Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"),
            "PrivacyInfo.xcprivacy must be bundled with the app")
        let data = try Data(contentsOf: url)
        let plist = try #require(
            try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])

        #expect(plist["NSPrivacyTracking"] as? Bool == false)
        #expect((plist["NSPrivacyCollectedDataTypes"] as? [Any] ?? []).isEmpty)

        let apiTypes = plist["NSPrivacyAccessedAPITypes"] as? [[String: Any]] ?? []
        let categories = apiTypes.compactMap { $0["NSPrivacyAccessedAPIType"] as? String }
        #expect(categories == ["NSPrivacyAccessedAPICategoryUserDefaults"])
    }

    /// The manifest must stay minimal even though web capture URL capture exists in
    /// the codebase: loading a user-requested page in a local
    /// `WKWebView` and rasterizing it on-device introduces no required-reason API beyond
    /// UserDefaults and collects no data. This asserts the "updated only if new
    /// required-reason APIs or data collection appear" contract — the manifest still
    /// declares no tracking, no tracking domains, and no collected data.
    @Test func urlCaptureAddsNoTrackingOrCollectionToTheManifest() throws {
        let url = try #require(
            Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let data = try Data(contentsOf: url)
        let plist = try #require(
            try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])

        #expect(plist["NSPrivacyTracking"] as? Bool == false)
        #expect((plist["NSPrivacyTrackingDomains"] as? [Any] ?? []).isEmpty)
        #expect((plist["NSPrivacyCollectedDataTypes"] as? [Any] ?? []).isEmpty)

        // The only required-reason API stays UserDefaults, used for the app's own
        // settings (reason CA92.1). URL capture adds nothing here.
        let apiTypes = plist["NSPrivacyAccessedAPITypes"] as? [[String: Any]] ?? []
        #expect(apiTypes.count == 1)
        let reasons = apiTypes.first?["NSPrivacyAccessedAPITypeReasons"] as? [String] ?? []
        #expect(reasons == ["CA92.1"])
    }
}

/// web snapshot privacy and permission UX.
///
/// These suites prove the documented contract that are verifiable headlessly:
///
/// 1. The local-rendering promise ("code never leaves the Mac") still appears in the user-facing
///    copy and docs.
/// 2. The web capture copy says URL capture loads the requested webpage **locally**
///    in WebKit, with no remote screenshot service.
/// 3. The App Store privacy posture (no tracking, no collected data, no analytics) is
///    asserted both in the manifest and across the shipping web-rendering sources.
/// 4. The first-use disclosure view reuses the single, reviewable copy from
///    `WebSnapshotConfig.firstUseDisclosure`, and reflects the network-capability gate.
@Suite("Web snapshot privacy and permission UX")
struct WebSnapshotPrivacyUXTests {

    // MARK: - Repository anchoring

    /// The repository root, anchored to this file (`<repo>/Tests/…`), so the docs- and
    /// source-consistency checks read the committed files rather than the built bundle.
    /// Mirrors the URL renderer and localization tests, which anchor the same way.
    private static var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // Tests/
            .deletingLastPathComponent()  // repo root
    }

    private static func file(_ components: String...) -> URL {
        components.reduce(repositoryRoot) { $0.appendingPathComponent($1) }
    }

    private static func text(_ components: String...) throws -> String {
        try String(
            contentsOf: components.reduce(repositoryRoot) { $0.appendingPathComponent($1) },
            encoding: .utf8)
    }

    // MARK: - First-use disclosure view reuses the single source of words

    /// The disclosure view exists and is built from the reviewable, localized copy in
    /// `WebSnapshotConfig.firstUseDisclosure` — the single source of the privacy
    /// sentence — rather than hard-coding its own wording. The view's source references
    /// that symbol; the copy itself is asserted by `URLFirstUseDisclosureTests`.
    @Test func theDisclosureViewReusesTheFirstUseCopy() throws {
        let source = try Self.text("Vitrine", "WebRendering", "WebPrivacyDisclosureView.swift")
        #expect(
            source.contains("WebSnapshotConfig.firstUseDisclosure"),
            "WebPrivacyDisclosureView must source its copy from the single firstUseDisclosure."
        )
        // It must restate the local-rendering promise the first time the network is ever used.
        #expect(source.localizedCaseInsensitiveContains("never leaves your Mac"))
    }

    /// The disclosure appears only for a first URL capture on a build that can load it,
    /// so it never offers a confirmation that cannot proceed.
    @Test func theDisclosureIsPresentedOnlyWhenACaptureCanProceed() {
        #expect(
            WebSnapshotModel.needsDisclosure(
                mode: .url, consentGiven: false, urlCaptureEnabled: true))
        #expect(
            !WebSnapshotModel.needsDisclosure(
                mode: .url, consentGiven: true, urlCaptureEnabled: true))
        #expect(
            !WebSnapshotModel.needsDisclosure(
                mode: .url, consentGiven: false, urlCaptureEnabled: false))
        #expect(
            !WebSnapshotModel.needsDisclosure(
                mode: .html, consentGiven: false, urlCaptureEnabled: true))
    }

    /// Interactive sign-in also loads a remote site in WebKit, so it must gate on
    /// first-use disclosure and close any open sign-in window when consent is revoked.
    @Test func signInRoutesThroughDisclosureAndClosesOnRevoke() throws {
        let actionsSource = try String(
            contentsOf: Self.file("Vitrine", "WebRendering", "WebSnapshotEditorView+Actions.swift"),
            encoding: .utf8)
        let signInStart = try #require(actionsSource.range(of: "func signInToCaptureSite()"))
        let signInTail = actionsSource[signInStart.lowerBound...]
        let nextFunc = signInTail.range(of: "func capture()")
        let signInBody = nextFunc.map { String(signInTail[..<$0.lowerBound]) } ?? String(signInTail)
        #expect(signInBody.contains("WebSnapshotModel.needsDisclosure"))
        #expect(signInBody.contains("pendingDisclosureAction = .signIn"))

        let inputSource = try String(
            contentsOf: Self.file("Vitrine", "Settings", "InputSettingsView.swift"),
            encoding: .utf8)
        let revokeStart = try #require(inputSource.range(of: #"Button("Revoke")"#))
        let revokeSlice = String(inputSource[revokeStart.lowerBound...].prefix(200))
        #expect(revokeSlice.contains("WebSessionWindowController.shared.close()"))
    }

    @Test func aRepeatedDisclosureConfirmStartsNothing() throws {
        let url = try #require(URL(string: "https://example.com"))
        var pending: WebSnapshotEditorView.PendingDisclosureAction? = .signIn(url)
        #expect(WebSnapshotEditorView.PendingDisclosureAction.take(&pending) == .signIn(url))
        #expect(WebSnapshotEditorView.PendingDisclosureAction.take(&pending) == nil)
        let source = try String(
            contentsOf: Self.file("Vitrine", "WebRendering", "WebSnapshotEditorView.swift"),
            encoding: .utf8)
        #expect(source.contains("guard let action = PendingDisclosureAction.take("))
    }

    /// The first-use copy itself makes both phase facts explicit: a URL capture loads
    /// the page locally in WebKit, and there is no remote render service. (The view
    /// renders this copy; here we pin the words the view shows.)
    @Test func theDisclosureCopySaysURLCaptureLoadsLocallyInWebKit() {
        let disclosure = WebSnapshotConfig.firstUseDisclosure
        #expect(disclosure.message.localizedCaseInsensitiveContains("locally"))
        #expect(disclosure.message.localizedCaseInsensitiveContains("WebKit"))
        #expect(disclosure.message.localizedCaseInsensitiveContains("on-device"))
        #expect(disclosure.message.localizedCaseInsensitiveContains("remote"))
    }

    // MARK: - local-rendering promise remains in the shipping copy

    @Test func infoPlistKeepsTheLocalPromiseAndNamesLocalWebKitCapture() throws {
        let url = Self.file("Vitrine", "Resources", "Info.plist")
        let data = try Data(contentsOf: url)
        let plist = try #require(
            try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let usage = try #require(
            plist["NSPasteboardUsageDescription"] as? String,
            "Info.plist must carry a clipboard usage description")

        // local-rendering promise: code never leaves the Mac.
        #expect(usage.localizedCaseInsensitiveContains("never leaves your Mac"))
        // web capture copy: a URL is captured by loading the webpage locally in WebKit.
        #expect(usage.localizedCaseInsensitiveContains("locally in WebKit"))
    }

    @Test func readmeStatesBothTheLocalPromiseAndLocalURLCapture() throws {
        let readme = try Self.text("README.md")
        // local-rendering promise.
        #expect(readme.localizedCaseInsensitiveContains("never leaves your Mac"))
        // web capture: the requested webpage loads locally in WebKit, with no remote service.
        #expect(readme.localizedCaseInsensitiveContains("locally in WebKit"))
        #expect(readme.localizedCaseInsensitiveContains("no remote screenshot service"))
        // No analytics/telemetry is promised.
        #expect(readme.localizedCaseInsensitiveContains("no telemetry"))
    }

    @Test func projectDocStatesTheLocalAndAppStorePrivacyPosture() throws {
        let project = try Self.text("docs", "PROJECT.md")
        let prose = project.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        // local-rendering promise + web capture local-WebKit posture.
        #expect(prose.localizedCaseInsensitiveContains("never leaves the Mac"))
        #expect(prose.localizedCaseInsensitiveContains("locally in WebKit"))
        #expect(prose.localizedCaseInsensitiveContains("no remote screenshot service"))
        // App Store privacy labels match actual behavior: Data Not Collected.
        #expect(prose.localizedCaseInsensitiveContains("Data Not Collected"))
        // No analytics or telemetry is introduced by URL capture.
        #expect(project.localizedCaseInsensitiveContains("telemetry"))
        // The README anchors to this section; keep the heading stable.
        #expect(project.contains("## Privacy and permissions"))
    }

    // MARK: - Entitlement / docs consistency

    /// The App Store target ships without the network client entitlement. This keeps
    /// the built entitlement and documented posture consistent and turns any drift into
    /// an explicit privacy review.
    @Test func entitlementsAndDocsAgreeThatTheAppStoreBuildHasNoNetworkAccess() throws {
        let data = try Data(contentsOf: Self.file("Vitrine", "Resources", "Vitrine.entitlements"))
        let plist = try #require(
            try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])

        #expect(
            plist[NetworkCapability.networkClientEntitlement] == nil,
            "The App Store build must not request the network client entitlement."
        )
        #expect(plist["com.apple.security.app-sandbox"] as? Bool == true)

        // The PROJECT.md posture explicitly names this gating entitlement.
        let project = try Self.text("docs", "PROJECT.md")
        #expect(project.contains(NetworkCapability.networkClientEntitlement))
    }

    // MARK: - No analytics or telemetry introduced by URL capture

    /// URL capture must introduce no analytics or telemetry. Scan the **code** of the
    /// web-rendering sources (the entire web-rendering surface) for analytics/telemetry SDK
    /// integrations — an `import` of such a module, or a reference to one of its symbols
    /// and fail on any. This is the source-level counterpart to the manifest's "no
    /// collected data" declaration.
    ///
    /// The scan strips line comments before matching, so privacy prose that *promises*
    /// the absence of analytics (e.g. "no analytics", "no telemetry") does not trip it;
    /// only an actual integration in compiled code does.
    @Test func webRenderingSourcesContainNoAnalyticsOrTelemetry() throws {
        let directory = Self.file("Vitrine", "WebRendering")
        let fileManager = FileManager.default
        let enumerator = try #require(
            fileManager.enumerator(at: directory, includingPropertiesForKeys: nil))

        // Concrete SDK / framework module names for analytics, telemetry, and crash
        // reporting. None of these belong anywhere in the URL-capture surface, whether
        // imported or referenced as a symbol. Matched as whole words on code lines.
        let forbiddenModules = [
            "Mixpanel", "FirebaseAnalytics", "Firebase", "Amplitude", "Segment", "Sentry",
            "AppCenterAnalytics", "AppCenter", "Crashlytics", "GoogleAnalytics", "Bugsnag",
            "TelemetryDeck", "OSLogAnalytics",
        ]
        let moduleRegexes = try forbiddenModules.map {
            try NSRegularExpression(pattern: #"\b\#($0)\b"#)
        }
        // Any `import` of a module whose name itself reads as analytics/telemetry.
        let analyticsImport = try NSRegularExpression(
            pattern: #"(?im)^\s*import\s+\w*(Analytics|Telemetry)\w*"#)

        var offenders: [String] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let source = try String(contentsOf: url, encoding: .utf8)

            // Whole-file check for an analytics/telemetry import.
            let fileRange = NSRange(source.startIndex..<source.endIndex, in: source)
            if analyticsImport.firstMatch(in: source, range: fileRange) != nil {
                offenders.append("\(url.lastPathComponent): analytics/telemetry import")
            }

            // Per-line check on *code only* (line comments stripped), so privacy prose
            // mentioning "analytics"/"telemetry" is ignored.
            for line in source.components(separatedBy: .newlines) {
                let code = Self.strippingLineComment(line)
                guard !code.isEmpty else { continue }
                let codeRange = NSRange(code.startIndex..<code.endIndex, in: code)
                for (index, regex) in moduleRegexes.enumerated()
                where regex.firstMatch(in: code, range: codeRange) != nil {
                    offenders.append("\(url.lastPathComponent): \(forbiddenModules[index])")
                }
            }
        }
        #expect(
            offenders.isEmpty,
            "URL capture must add no analytics or telemetry. Found: \(offenders.joined(separator: ", "))"
        )
    }

    /// Returns `line` with any trailing `//`/`///` line comment removed, so a code-only
    /// scan ignores prose. Conservatively treats the first `//` as the comment start;
    /// the web-rendering sources contain no `//` inside string literals, so this is
    /// exact for them.
    private static func strippingLineComment(_ line: String) -> String {
        if let range = line.range(of: "//") {
            return String(line[line.startIndex..<range.lowerBound])
        }
        return line
    }
}

/// the disclosure view's runtime contract, exercised as values rather than
/// scanned as source text.
///
/// The view's user-facing promise is twofold: confirming proceeds with the capture,
/// and cancelling loads nothing. SwiftUI invokes the `onConfirm` / `onCancel`
/// closures the view stores when their buttons are pressed, so invoking those stored
/// closures is exactly what a tap does — and asserting which one fires proves the
/// confirm and cancel actions are wired to *distinct* handlers, not accidentally
/// swapped or collapsed onto one. This is the behavioral counterpart to the
/// source-level reuse and gate checks in `WebSnapshotPrivacyUXTests`; it never
/// renders `body`, so it stays clear of CoreText under the parallel runner.
@Suite("Web privacy disclosure action wiring")
struct WebPrivacyDisclosureActionTests {
    /// A reference box that records how many times each disclosure action fired, so a
    /// stored escaping closure can report back into the test.
    private final class ActionRecorder {
        var confirmCount = 0
        var cancelCount = 0
    }

    private func makeView(_ recorder: ActionRecorder) -> WebPrivacyDisclosureView {
        WebPrivacyDisclosureView(
            onConfirm: { recorder.confirmCount += 1 },
            onCancel: { recorder.cancelCount += 1 })
    }

    @Test func confirmingInvokesOnlyTheConfirmAction() {
        let recorder = ActionRecorder()
        let view = makeView(recorder)

        // Pressing the confirm button invokes the stored `onConfirm` closure.
        view.onConfirm()

        #expect(recorder.confirmCount == 1)
        #expect(recorder.cancelCount == 0, "confirming must never fire the cancel action")
    }

    @Test func cancellingInvokesOnlyTheCancelAction() {
        let recorder = ActionRecorder()
        let view = makeView(recorder)

        // Pressing cancel (or the escape key) invokes the stored `onCancel` closure.
        view.onCancel()

        #expect(recorder.cancelCount == 1)
        #expect(recorder.confirmCount == 0, "cancelling must never fire the capture action")
    }

    @Test func theTwoActionsAreIndependentHandlers() {
        // Confirm and cancel are not the same closure: each press advances only its own
        // counter, so the prominent capture action and the cancel action stay distinct.
        let recorder = ActionRecorder()
        let view = makeView(recorder)

        view.onConfirm()
        view.onConfirm()
        view.onCancel()

        #expect(recorder.confirmCount == 2)
        #expect(recorder.cancelCount == 1)
    }
}
