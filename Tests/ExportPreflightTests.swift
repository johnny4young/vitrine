import AppKit
import Foundation
import SwiftUI
import Testing
import VitrineDomain
import VitrineRendering

@testable import Vitrine

// Assembled at runtime so secret-shaped fixtures never trip push protection.
private let token = "gh" + "p_" + String(repeating: "x", count: 36)
private let awsKey = "AK" + "IA" + String(repeating: "A", count: 16)
private let email = "ana" + "@" + "studio.dev"
private let card = "4242 4242 " + "4242 4242"

/// A resolver's answer; a redaction takes every flagged row with a bar cover.
private enum Answer {
    case cancel, proceed, redact

    func choice(for report: ExportPreflight) -> ExportPreflightPrompt.Choice {
        switch self {
        case .cancel: .cancel
        case .proceed: .proceed
        case .redact: .redact(lines: report.redactableLines, cover: .bar)
        }
    }
}

private func codeConfig(_ code: String) -> SnapshotConfig {
    var config = SnapshotConfig()
    config.code = code
    config.language = .swift
    return config
}

@Suite("Export pre-flight report")
struct ExportPreflightReportTests {
    @Test func cleanDocumentsHaveNothingToFlag() {
        #expect(ExportPreflight(codeConfig("let answer = 42"), payload: .image).isClean)
        var image = codeConfig("let hidden = \"\(token)\"")
        image.foregroundImage = ImageReference(fileName: "a.png")
        #expect(
            ExportPreflight(image, payload: .image).isClean,
            "Hidden source is not part of an image export")
    }

    @Test func namesRowsAndKindsAndNeverTheMatchedText() {
        let report = ExportPreflight(
            codeConfig("let a = 1\nlet b = \"\(token)\"\nlet c = \"\(awsKey)\""),
            payload: .image)
        #expect(report.redactableLines == [2, 3])
        #expect(
            report.findings.contains { $0.location == .lines(2...2) && $0.kind == "github-token" })
        #expect(
            report.findings.contains { $0.location == .lines(3...3) && $0.kind == "aws-access-key" }
        )
        #expect(!String(describing: report).contains(token))
        #expect(!String(describing: report).contains(awsKey))
    }

    @Test func personalDataIsFlaggedOnRowsAndLabels() {
        var config = codeConfig("let a = 1\nlet to = \"\(email)\"\nlet card = \"\(card)\"")
        config.windowTitle = "10.0.12.7"
        let report = ExportPreflight(config, payload: .image)
        #expect(
            report.findings == [
                .init(location: .lines(2...2), kind: "email-address"),
                .init(location: .lines(3...3), kind: "card-number"),
                .init(location: .label, kind: "ip-address"),
            ])
        #expect(report.redactableLines == [2, 3])
        #expect(report.redactions(adding: [1...1], lines: [3, 9]) == [1...1, 3...3])
        #expect(report.lines(of: report.findings.prefix(1)) == [2])
    }

    @Test func privateKeyBlockReadsAsOneFindingButRedactsEveryRow() {
        let pem = [
            "-----BEGIN RSA PRIVATE " + "KEY-----", "bWF0ZXJpYWw=", "bW9yZQ==",
            "-----END RSA PRIVATE " + "KEY-----",
        ]
        let report = ExportPreflight(
            codeConfig((["let a = 1"] + pem).joined(separator: "\n")), payload: .image)
        #expect(report.findings == [.init(location: .lines(2...5), kind: "private-key")])
        #expect(report.redactableLines == [2, 3, 4, 5])
        #expect(report.redactions(adding: []) == [2...5])
    }

    @Test func redactingOnlyTheBannerStillFlagsTheKeyBody() {
        var config = codeConfig(
            ["-----BEGIN RSA PRIVATE " + "KEY-----", "bWF0ZXJpYWw="].joined(separator: "\n"))
        config.redactedLineRanges = [1...1]
        #expect(ExportPreflight(config, payload: .image).redactableLines == [2])
        config.redactedLineRanges = [1...2]
        #expect(ExportPreflight(config, payload: .image).isClean)
    }

    @Test func redactionKeepsExistingRanges() {
        let report = ExportPreflight(codeConfig("a\n\(token)"), payload: .image)
        #expect(report.redactions(adding: [5...6]) == [2...2, 5...6])
    }

    @Test func redactedExportCarriesTheSecretInNoTextOutput() {
        var config = codeConfig("let a = 1\nlet b = \"\(token)\"")
        config.redactedLineRanges = ExportPreflight(config, payload: .image).redactions(adding: [])
        for text in [
            config.sidecarText, config.richClipboardText,
            MarkdownExport.document(for: config, imageSource: "image.png"),
            HTMLExport.document(for: config, imageSource: "image.png"),
        ] {
            #expect(!text.contains(token))
        }
    }

    @Test func terminalRowsAreScreenRowsNotTranscriptLines() {
        var config = SnapshotConfig()
        config.language = .terminal
        config.code = "first\n\u{1B}[31m\(token)\u{1B}[0m\n"
        #expect(ExportPreflight(config, payload: .image).redactableLines == [2])
    }

    @Test func overwrittenTerminalSecretOnlyMattersWhereTheTranscriptTravels() throws {
        var config = SnapshotConfig()
        config.language = .terminal
        config.code = "\(token)\r\u{1B}[2Kclean\n"
        try #require(!config.sidecarText.contains(token))

        #expect(
            ExportPreflight(config, payload: .image).isClean,
            "The image and sidecars show the resolved screen")
        let link = ExportPreflight(config, payload: .transcript)
        #expect(link.findings == [.init(location: .terminalTranscript, kind: "github-token")])
        #expect(link.redactableLines.isEmpty)

        config.redactedLineRanges = [1...1]
        #expect(
            ExportPreflight(config, payload: .transcript).isClean,
            "Any redaction already drops the transcript from a share link")
    }

    @Test func headerAnnotationAndDescriptionTextAreFlaggedButNotRedactable() throws {
        var config = codeConfig("let a = 1")
        config.metadata = SnapshotMetadata(title: "key \(token)")
        config.altText = try SnapshotAltText.normalized(awsKey)
        let report = ExportPreflight(config, payload: .text)
        #expect(report.redactableLines.isEmpty)
        #expect(Set(report.findings.map(\.location)) == [.label])
        #expect(Set(report.findings.map(\.kind)) == ["github-token", "aws-access-key"])
    }

    @Test func descriptionOnlyMattersWhereItIsDelivered() throws {
        var config = codeConfig("let a = 1")
        config.altText = try SnapshotAltText.normalized(token)
        #expect(ExportPreflight(config, payload: .image).isClean, "Pixels never carry alt text")
        #expect(!ExportPreflight(config, payload: .text).isClean)
        #expect(!ExportPreflight(config, payload: .transcript).isClean)
    }

    @Test func aShareLinkReportsAnOverwrittenSecretBesideAVisibleOne() throws {
        let hidden = "gh" + "p_" + String(repeating: "y", count: 36)
        var config = SnapshotConfig()
        config.language = .terminal
        config.code = "\(hidden)\r\u{1B}[2K\n\(awsKey)\n"
        try #require(!config.sidecarText.contains(hidden))

        let link = ExportPreflight(config, payload: .transcript)
        #expect(link.redactableLines == [2])
        #expect(link.findings.contains(.init(location: .terminalTranscript, kind: "github-token")))
        #expect(
            !ExportPreflight(config, payload: .image).findings.contains {
                $0.kind == "github-token"
            })
    }

    @Test func aShareLinkAcknowledgementCoversTheTranscriptItDelivers() {
        func config(hidden: String) -> SnapshotConfig {
            var config = SnapshotConfig()
            config.language = .terminal
            config.code = "\(hidden)\r\u{1B}[2K\n\(awsKey)\n"
            return config
        }
        let first = config(hidden: token)
        let second = config(hidden: "gh" + "p_" + String(repeating: "y", count: 36))
        #expect(first.sidecarText == second.sidecarText, "Both documents show the same screen")
        #expect(
            ExportPreflight(first, payload: .transcript).acknowledgement(for: .copy)
                != ExportPreflight(second, payload: .transcript).acknowledgement(for: .copy))
    }

    @Test func acknowledgementSeparatesWhatIsDelivered() {
        let config = codeConfig(token)
        let image = ExportPreflight(config, payload: .image).acknowledgement(for: .copy)
        #expect(image != ExportPreflight(config, payload: .text).acknowledgement(for: .copy))
        #expect(image != ExportPreflight(config, payload: .transcript).acknowledgement(for: .copy))
    }

    @Test func acknowledgementFollowsContentAndDestination() {
        let config = codeConfig(token)
        let report = ExportPreflight(config, payload: .image)
        #expect(
            report.acknowledgement(for: .copy)
                == ExportPreflight(config, payload: .image).acknowledgement(for: .copy))
        #expect(report.acknowledgement(for: .copy) != report.acknowledgement(for: .share))
        let other = codeConfig("gh" + "p_" + String(repeating: "y", count: 36))
        #expect(
            report.acknowledgement(for: .copy)
                != ExportPreflight(other, payload: .image).acknowledgement(for: .copy)
        )
    }
}

@Suite("Export pre-flight gate")
struct ExportPreflightGateTests {
    private final class ResolverSpy {
        var calls: [ExportPreflight.Action] = []
        var answer = Answer.cancel

        var presentation: EditorPresentation {
            EditorPresentation(
                presentPin: { _ in }, presentShare: { _, _ in }, batchExport: .noOp,
                resolvePreflight: { [self] report, action, _ in
                    calls.append(action)
                    return answer.choice(for: report)
                })
        }
    }

    private func settings(_ code: String) -> AppSettings {
        let settings = AppSettings(defaults: testDefaults())
        settings.config.code = code
        settings.config.language = .swift
        return settings
    }

    @Test func aCleanDocumentNeverAsks() {
        let spy = ResolverSpy()
        #expect(
            spy.presentation.clearsPreflight(
                of: settings("let a = 1"), for: .copy, delivering: .image))
        #expect(spy.calls.isEmpty)
    }

    @Test func cancelStopsTheExportAndLeavesTheDocumentAlone() {
        let spy = ResolverSpy()
        let document = settings("let a = \"\(token)\"")
        #expect(!spy.presentation.clearsPreflight(of: document, for: .save, delivering: .image))
        #expect(spy.calls == [.save])
        #expect(document.config.redactedLineRanges.isEmpty)
    }

    @Test func redactAppliesOnlyAfterTheChoiceAndMergesWithManualRanges() {
        let spy = ResolverSpy()
        spy.answer = .redact
        let document = settings("let a = 1\nlet b = \"\(token)\"\nlet c = 3\nlet d = 4")
        document.config.redactedLineRanges = [4...4]
        #expect(spy.presentation.clearsPreflight(of: document, for: .copy, delivering: .image))
        #expect(document.exportConfig.redactedLineRanges == [2...2, 4...4])
        #expect(!document.exportConfig.sidecarText.contains(token))

        spy.calls = []
        #expect(spy.presentation.clearsPreflight(of: document, for: .copy, delivering: .image))
        #expect(spy.calls.isEmpty, "A redacted document has nothing left to flag")
    }

    @Test func anywayKeepsTheExportAndAsksOncePerDestinationAndContent() {
        let spy = ResolverSpy()
        spy.answer = .proceed
        let document = settings("let a = \"\(token)\"")
        #expect(spy.presentation.clearsPreflight(of: document, for: .copy, delivering: .image))
        #expect(document.exportConfig.redactedLineRanges.isEmpty)
        #expect(document.exportConfig.sidecarText.contains(token), "The export stays as requested")

        #expect(spy.presentation.clearsPreflight(of: document, for: .copy, delivering: .image))
        #expect(spy.calls == [.copy])
        #expect(spy.presentation.clearsPreflight(of: document, for: .share, delivering: .image))
        #expect(spy.calls == [.copy, .share])

        document.config.code += "\nlet more = 1"
        #expect(spy.presentation.clearsPreflight(of: document, for: .copy, delivering: .image))
        #expect(spy.calls == [.copy, .share, .copy], "Edited content is a new decision")
    }

    @Test func aShareLinkAsksAboutTerminalHistoryTheImageDoesNotShow() {
        let spy = ResolverSpy()
        let document = settings("\(token)\r\u{1B}[2Kclean\n")
        document.config.language = .terminal
        #expect(spy.presentation.clearsPreflight(of: document, for: .copy, delivering: .image))
        #expect(spy.calls.isEmpty)
        #expect(
            !spy.presentation.clearsPreflight(of: document, for: .copy, delivering: .transcript))
    }

    @Test func anywayOnTheImageDoesNotCoverItsTextForms() {
        let spy = ResolverSpy()
        spy.answer = .proceed
        let document = settings("let a = \"\(token)\"")
        #expect(spy.presentation.clearsPreflight(of: document, for: .copy, delivering: .image))
        #expect(spy.presentation.clearsPreflight(of: document, for: .copy, delivering: .text))
        #expect(spy.presentation.clearsPreflight(of: document, for: .copy, delivering: .transcript))
        #expect(spy.calls == [.copy, .copy, .copy], "Each exposure is its own decision")
        #expect(spy.presentation.clearsPreflight(of: document, for: .copy, delivering: .text))
        #expect(spy.calls.count == 3)
    }

    @Test func textRidersMakeAnImageCopyATextPayload() {
        let document = settings("let a = 1")
        document.export.richClipboard = false
        document.export.textSidecar = false
        #expect(EditorPresentation.copyPayload(of: document) == .image)
        document.export.textSidecar = true
        #expect(EditorPresentation.copyPayload(of: document) == .text)
        document.export.textSidecar = false
        document.export.richClipboard = true
        #expect(EditorPresentation.copyPayload(of: document) == .text)
        document.export.format = .png
        #expect(EditorPresentation.savePayload(of: document) == .image)
        document.export.format = .pdf
        #expect(EditorPresentation.savePayload(of: document) == .text)
    }

    @Test func aDocumentThatChangesDuringTheDialogIsCheckedAgain() {
        let document = settings("let a = \"\(token)\"")
        var calls = 0
        let presentation = EditorPresentation(
            presentPin: { _ in }, presentShare: { _, _ in }, batchExport: .noOp,
            resolvePreflight: { report, _, _ in
                calls += 1
                // An asynchronous format landing while the dialog is open moves the secret.
                if calls == 1 { document.config.code = "// header\nlet a = \"\(token)\"" }
                return Answer.redact.choice(for: report)
            })
        #expect(presentation.clearsPreflight(of: document, for: .copy, delivering: .text))
        #expect(calls == 2)
        #expect(document.exportConfig.redactedLineRanges == [2...2])
        #expect(!document.exportConfig.sidecarText.contains(token))
    }

    @Test func anywayDoesNotCoverContentThatChangedDuringTheDialog() {
        let document = settings("let a = \"\(token)\"")
        var calls = 0
        let presentation = EditorPresentation(
            presentPin: { _ in }, presentShare: { _, _ in }, batchExport: .noOp,
            resolvePreflight: { _, _, _ in
                calls += 1
                if calls == 1 { document.config.code = "let b = \"\(awsKey)\"" }
                return calls == 1 ? .proceed : .cancel
            })
        #expect(!presentation.clearsPreflight(of: document, for: .copy, delivering: .text))
        #expect(calls == 2)
    }

    @Test func aPartialRedactionKeepsItsCoverAndIsNotAskedAgain() {
        let document = settings("let a = \"\(token)\"\nlet b = \"\(card)\"")
        var calls = 0
        let presentation = EditorPresentation(
            presentPin: { _ in }, presentShare: { _, _ in }, batchExport: .noOp,
            resolvePreflight: { _, _, _ in
                calls += 1
                return .redact(lines: [1], cover: .bar)
            })
        #expect(presentation.clearsPreflight(of: document, for: .copy, delivering: .image))
        #expect(document.config.redactedLineRanges == [1...1])
        #expect(document.config.redactionCover == .bar)
        #expect(presentation.clearsPreflight(of: document, for: .copy, delivering: .image))
        #expect(calls == 1, "The row switched off was reviewed")
    }

    @Test func theMenuCopyAsksBeforeTouchingThePasteboard() throws {
        let spy = ResolverSpy()
        let document = settings("let a = \"\(token)\"")
        document.export.textSidecar = true
        document.outputBehavior.closeAfterCopy = false
        let session = EditorSession(
            identity: EditorWindowIdentity(index: 61),
            environment: AppEnvironment(defaults: testDefaults()),
            feedback: .noOp, presentation: spy.presentation, settings: document)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        session.copyImage(closing: nil, pasteboard: pasteboard)
        #expect(spy.calls == [.copy])
        #expect(pasteboard.pasteboardItems?.isEmpty ?? true)

        spy.answer = .redact
        session.copyImage(closing: nil, pasteboard: pasteboard)
        let text = try #require(pasteboard.string(forType: .string))
        #expect(text.contains(SnapshotConfig.redactedLinePlaceholder))
        #expect(!text.contains(token))
    }
}

@Suite("Code steps pre-flight")
struct StepsPreflightTests {
    private static let clean = ["let a = 1", "let a = 2"]

    private func settings(_ steps: [String], active: Int? = 0) -> AppSettings {
        let settings = AppSettings(defaults: testDefaults())
        var config = codeConfig(active.map { steps[$0] } ?? "let draft = 0")
        config.codeSteps = steps
        config.activeCodeStep = active
        settings.config = config
        return settings
    }

    private func presentation(
        _ answer: Answer, asked: @escaping (ExportPreflight, SnapshotConfig) -> Void
    ) -> EditorPresentation {
        EditorPresentation(
            presentPin: { _ in }, presentShare: { _, _ in }, batchExport: .noOp,
            resolvePreflight: { report, action, config in
                #expect(action == .export)
                asked(report, config)
                return answer.choice(for: report)
            })
    }

    /// Opens the export once per answer and returns every report the prompt was given.
    private func reports(_ settings: AppSettings, cancelled: Bool = true) -> [ExportPreflight] {
        var reports: [ExportPreflight] = []
        let gate = presentation(cancelled ? .cancel : .proceed) { report, _ in
            reports.append(report)
        }
        #expect(gate.clearsStepsPreflight(of: settings) == !cancelled)
        return reports
    }

    @Test func cleanStepsOpenWithoutAsking() {
        let settings = settings(Self.clean)
        #expect(reports(settings, cancelled: false).isEmpty)
        let check = StepsVideoExportView.Check(settings.config).status(fades: false)
        #expect(check.kind == .passed)
        #expect(check.text == String(localized: "No secrets found"))
    }

    @Test func anEmailInTheSecondStepAsksAndIsNotCalledClean() {
        let settings = settings(["let a = 1", "let a = 2\nlet to = \"\(email)\""])
        let reports = reports(settings)
        #expect(reports.count == 1)
        #expect(reports.first?.findings.map(\.kind) == ["email-address"])
        for fades in [false, true] {
            let check = StepsVideoExportView.Check(settings.config).status(fades: fades)
            #expect(check.kind == .warning)
            #expect(check.text == String(localized: "\(1) things look private"))
        }
    }

    @Test func aTokenInTheWindowTitleAsksOnceAndIsNotCalledClean() {
        let settings = settings(Self.clean)
        settings.config.windowTitle = token
        let reports = reports(settings)
        #expect(reports.first?.findings == [.init(location: .label, kind: "github-token")])
        let check = StepsVideoExportView.Check(settings.config).status(fades: false)
        #expect(check.kind == .warning)
        #expect(check.text == String(localized: "\(1) possible secrets"))
    }

    @Test func anywayOpensTheSheetAndIsRememberedUntilAStepChanges() {
        let settings = settings(["let a = 1", "let to = \"\(email)\""])
        #expect(reports(settings, cancelled: false).count == 1)
        #expect(reports(settings, cancelled: false).isEmpty)
        settings.config.codeSteps[1] += "\nlet b = 2"
        #expect(reports(settings, cancelled: false).count == 1)
    }

    @Test func thePromptNamesTheStepAndOffersNoRedaction() throws {
        let settings = settings(["let a = 1", "let a = 2\nlet to = \"\(email)\""], active: 1)
        let report = try #require(reports(settings).first)
        let model = ExportPreflightModel(report: report, action: .export, config: settings.config)
        let place = String(localized: "Step \(2)") + " · " + String(localized: "Line \(2)")
        #expect(model.rows.map(\.place) == [place])
        #expect(!model.canRedact, "Steps refuse redactions")
        #expect(model.preview.redactedLineRanges == [2...2], "The thumbnail never shows the match")
    }

    @Test func thePromptShowsAnExportedStepRatherThanALooseDraft() {
        let settings = settings(["let to = \"\(email)\"", "let a = 2"], active: nil)
        var shown: SnapshotConfig?
        let gate = presentation(.cancel) { shown = $1 }
        #expect(!gate.clearsStepsPreflight(of: settings))
        #expect(shown?.code == settings.config.codeSteps[0])
        #expect(shown?.activeCodeStep == 0)
    }

    @Test func aCredentialInAStepIsRefusedByTheSheetInsteadOfOffered() {
        let settings = settings(["let to = \"\(email)\"", "let a = \"\(token)\""])
        #expect(reports(settings, cancelled: false).isEmpty)
        let check = StepsVideoExportView.Check(settings.config).status(fades: false)
        #expect(check.kind == .warning)
        #expect(check.text == StepsVideoExportView.message(for: .secret(step: 1)))
    }
}

@Suite("Quick capture pre-flight", .serialized)
struct QuickCapturePreflightTests {
    private func settings(autoCopy: Bool) -> AppSettings {
        let settings = AppSettings(defaults: testDefaults())
        settings.outputBehavior.autoCopy = autoCopy
        settings.outputBehavior.alsoSaveToFile = false
        return settings
    }

    @Test func cancelRecordsAndCopiesNothing() {
        let recents = RecentsStore(defaults: testDefaults())
        var consentAsked = false
        let result = QuickCapture.capture(
            settings: settings(autoCopy: true), recents: recents,
            clipboard: { "let a = \"\(token)\"" },
            historyConsent: { _ in
                consentAsked = true
                return .doNotSave
            },
            preflight: { _, _, _ in .cancel })
        #expect(result == .nonProducing(.cancelled))
        #expect(recents.captures.isEmpty)
        #expect(!consentAsked)
    }

    @Test func redactSanitizesTheCaptureSoHistoryNeedsNoConsent() throws {
        let recents = RecentsStore(defaults: testDefaults())
        var consentAsked = false
        let result = QuickCapture.capture(
            settings: settings(autoCopy: true), recents: recents,
            clipboard: { "let a = 1\nlet b = \"\(token)\"" },
            historyConsent: { _ in
                consentAsked = true
                return .doNotSave
            },
            preflight: { report, action, _ in
                #expect(action == .copy)
                return Answer.redact.choice(for: report)
            })
        #expect(result.outcome == .copied)
        #expect(!consentAsked)
        let capture = try #require(recents.captures.first)
        #expect(!capture.code.contains(token))
    }

    @Test func cleanCaptureAndNoOutputNeverAsk() {
        let asked = {
            (
                _: ExportPreflight, _: ExportPreflight.Action, _: SnapshotConfig
            )
                -> ExportPreflightPrompt.Choice in
            Issue.record("A capture with nothing to flag or nowhere to go must not ask")
            return .cancel
        }
        let clean = QuickCapture.capture(
            settings: settings(autoCopy: true), recents: RecentsStore(defaults: testDefaults()),
            clipboard: { "let a = 1" }, preflight: asked)
        #expect(clean.outcome == .copied)
        let noOutput = QuickCapture.capture(
            settings: settings(autoCopy: false), recents: RecentsStore(defaults: testDefaults()),
            clipboard: { "let a = \"\(token)\"" }, historyConsent: { _ in .doNotSave },
            preflight: asked)
        #expect(noOutput.outcome == .rendered)
    }

    @Test func theDialogNamesEveryOutputTheCaptureWillWrite() {
        var actions: [ExportPreflight.Action] = []
        for (autoCopy, save) in [(true, true), (true, false), (false, true)] {
            let settings = settings(autoCopy: autoCopy)
            settings.outputBehavior.alsoSaveToFile = save
            _ = QuickCapture.capture(
                settings: settings, recents: RecentsStore(defaults: testDefaults()),
                clipboard: { "let a = \"\(token)\"" },
                preflight: { _, action, _ in
                    actions.append(action)
                    return .cancel
                })
        }
        #expect(actions == [.copyAndSave, .copy, .save])
    }

    @Test func cancelledFeedbackSaysNothingLeft() {
        let feedback = Notifier.feedback(for: .cancelled)
        #expect(feedback.message == String(localized: "Nothing was exported"))
        #expect(feedback.category == .info)
    }
}

@Suite("Export pre-flight prompt")
struct ExportPreflightPromptTests {
    private func report(_ code: String) -> ExportPreflight {
        ExportPreflight(codeConfig(code), payload: .image)
    }

    private func model(
        _ config: SnapshotConfig, action: ExportPreflight.Action = .copy
    )
        -> ExportPreflightModel
    {
        ExportPreflightModel(
            report: ExportPreflight(config, payload: .image), action: action, config: config)
    }

    @Test func rowsNamePlacesAndKindsButNeverTheMatchedText() throws {
        var config = codeConfig(
            "-----BEGIN RSA PRIVATE " + "KEY-----\nbWF0ZXJpYWw=\nlet to = \"\(email)\"")
        config.metadata = SnapshotMetadata(caption: awsKey)
        let rows = ExportPreflightPrompt.rows(for: ExportPreflight(config, payload: .image))
        #expect(rows.map(\.place) == ["Lines 1–3", "Line 3", "Header"])
        #expect(rows.map(\.kind) == ["Private key", "Email address", "AWS access key"])
        #expect(rows.map(\.isRedactable) == [true, true, false])
        #expect(rows.allSatisfy { !$0.kind.contains(email) && !$0.place.contains(awsKey) })

        var terminal = SnapshotConfig()
        terminal.language = .terminal
        terminal.code = "\(token)\r\u{1B}[2Kclean\n"
        let transcript = ExportPreflightPrompt.rows(
            for: ExportPreflight(terminal, payload: .transcript))
        #expect(transcript.map(\.place) == ["Transcript"])
        #expect(transcript.allSatisfy { !$0.isRedactable })
    }

    @Test func everyFlaggedRowStartsRedactedWithTheDocumentsCover() {
        var config = codeConfig("let a = \"\(token)\"\nlet b = 1\nlet c = \"\(card)\"")
        config.redactionCover = .color
        let model = model(config, action: .save)
        #expect(model.canRedact)
        #expect(model.redactedLines == [1, 3])
        model.redact()
        #expect(model.choice == .redact(lines: [1, 3], cover: .color))
    }

    @Test func aRowSwitchedOffStaysVisibleUnlessAnotherFindingSharesIt() {
        let model = model(codeConfig("let a = \"\(token)\" // \(email)\nlet b = \"\(card)\""))
        let rows = model.rows
        #expect(rows.map(\.kind) == ["GitHub token", "Email address", "Card number"])
        model.isRedacted(rows[2]).wrappedValue = false
        #expect(model.redactedLines == [1])
        model.isRedacted(rows[1]).wrappedValue = false
        #expect(model.redactedLines == [1], "The token on the same row still covers it")
        model.isRedacted(rows[0]).wrappedValue = false
        #expect(model.redactedLines.isEmpty)
        model.cover = .bar
        model.redact()
        #expect(model.choice == .redact(lines: [], cover: .bar))
    }

    @Test func thePreviewShowsTheRedactionAsChosen() {
        var config = codeConfig("let a = \"\(token)\"\nlet b = \"\(card)\"\nlet c = 3")
        config.redactedLineRanges = [3...3]
        let model = model(config)
        model.isRedacted(model.rows[1]).wrappedValue = false
        model.cover = .bar
        #expect(model.preview.redactedLineRanges == [1...1, 3...3])
        #expect(model.preview.redactionCover == .bar)
    }

    @Test func thePreviewKeepsBlurBoxesButNotAnnotationText() {
        var config = codeConfig("let a = \"\(token)\"")
        config.annotations = [
            Annotation(kind: .blur, start: .zero, end: CGPoint(x: 40, y: 20)),
            Annotation(kind: .text, start: .zero, end: .zero, text: "note"),
        ]
        #expect(model(config).preview.annotations.map(\.kind) == [.blur])
    }

    @Test func thePreviewLeavesOutAFlaggedHeader() {
        var config = codeConfig("let a = 1")
        config.windowTitle = "Deploy"
        config.metadata.caption = "key \(token)"
        let preview = model(config).preview
        #expect(preview.windowTitle.isEmpty)
        #expect(preview.metadata.caption == nil)
        var clean = codeConfig("let a = \"\(token)\"")
        clean.windowTitle = "Deploy"
        #expect(model(clean).preview.windowTitle == "Deploy")
    }

    @Test func withNothingToRedactOnlyCancelAndAnywayRemain() {
        var config = codeConfig("let a = 1")
        config.metadata = SnapshotMetadata(title: email)
        let model = model(config)
        #expect(!model.canRedact)
        #expect(model.rows.map(\.isRedactable) == [false])
        model.finish(.proceed)
        #expect(model.choice == .proceed)
    }

    @Test func bothOutputsAreNamedOnTheButtons() {
        #expect(
            ExportPreflightPrompt.redactTitle(count: 1, action: .copyAndSave)
                == String(localized: "Redact \(1), copy and save"))
        #expect(
            ExportPreflightPrompt.anywayTitle(for: .copyAndSave)
                == String(localized: "Copy and save anyway"))
    }

    @Test func theSheetIsAFixedWidthPanelThatClosesOnAChoice() throws {
        let model = model(codeConfig("let a = \"\(token)\""))
        let panel = ExportPreflightPrompt.makePanel(model)
        #expect(panel.frame.width == ExportPreflightPrompt.width)
        #expect(
            panel.frame.height > 200, "\(panel.frame) \(panel.contentView?.fittingSize ?? .zero)")
        #expect(!panel.hidesOnDeactivate, "A modal run waits on it while another app is frontmost")
        var finished = false
        model.onFinish = { finished = true }
        model.finish(.cancel)
        #expect(finished && model.choice == .cancel)
    }

    @Test func coverNamesAreLocalized() throws {
        let spanish = try #require(
            Bundle.main.path(forResource: "es", ofType: "lproj").flatMap(Bundle.init(path:)))
        #expect(
            RedactionCover.allCases.map { RedactionCoverPicker.name($0) } == [
                "Bar", "Blur", "Color",
            ])
        #expect(
            RedactionCover.allCases.map { RedactionCoverPicker.name($0, bundle: spanish) } == [
                "Barra", "Desenfoque", "Color",
            ])
    }

    @Test func recentsExportPreflightGatesAndAppliesRedactions() throws {
        let sensitive = codeConfig("let ok = 1\nlet secret = \"\(token)\"")
        #expect(
            ExportPreflightPrompt.prepareRecentsExport(
                sensitive, payload: .image, resolve: { _, _, _ in .cancel }) == nil)

        let redacted = try #require(
            ExportPreflightPrompt.prepareRecentsExport(
                sensitive, payload: .text,
                resolve: { report, _, _ in .redact(lines: report.redactableLines, cover: .bar) }))
        #expect(redacted.redactedLineRanges == [2...2])
        #expect(!redacted.sidecarText.contains(token))

        let clean = codeConfig("let ok = 1")
        let passed = ExportPreflightPrompt.prepareRecentsExport(
            clean, payload: .image,
            resolve: { _, _, _ in
                Issue.record("Clean recents capture must not prompt")
                return .cancel
            })
        #expect(passed == clean)
    }

    @Test func recentsSourceCopyChecksTheTranscriptItCopies() throws {
        var terminal = SnapshotConfig()
        terminal.language = .terminal
        terminal.code = "export TOKEN=\(token)\r\u{1B}[2K\nok\n"
        try #require(!terminal.sidecarText.contains(token))

        var asked: ExportPreflight?
        let cancelled = ExportPreflightPrompt.prepareRecentsSource(
            terminal,
            resolve: { report, _, _ in
                asked = report
                return .cancel
            })
        #expect(cancelled == nil)
        #expect(asked?.findings.contains { $0.location == .terminalTranscript } == true)
        #expect(
            ExportPreflightPrompt.prepareRecentsSource(terminal, resolve: { _, _, _ in .proceed })
                == terminal.code)

        let sensitive = codeConfig("let ok = 1\nlet secret = \"\(token)\"")
        let redacted = try #require(
            ExportPreflightPrompt.prepareRecentsSource(
                sensitive,
                resolve: { report, _, _ in .redact(lines: report.redactableLines, cover: .bar) }))
        #expect(!redacted.contains(token))
    }
}

@Suite("Prompt focus")
struct PromptFocusTests {
    @Test func focusReturnsOnceAfterEveryPromptIsAnswered() {
        var events: [String] = []
        let focus = PromptFocus { events.append("return") }
        focus.asking { events.append("preflight") }
        focus.asking { events.append("history") }
        events.append("delivered")
        focus.finish()
        #expect(events == ["preflight", "history", "delivered", "return"])
    }

    @Test func noPromptMeansFocusIsLeftAlone() {
        var returned = false
        PromptFocus { returned = true }.finish()
        #expect(!returned)
    }

    @Test func aVisibleVitrineWindowDoesNotKeepFocusAfterAPrompt() {
        #expect(
            AppActivation.shouldReturnFocusAfterPrompt(
                previousProcessID: 42, appIsActive: true, appProcessID: 7))
    }

    @Test(arguments: [(pid_t?.none, true), (pid_t?.some(7), true), (pid_t?.some(42), false)])
    func focusStaysWithNoTargetOrIfTheUserAlreadyLeft(previous: pid_t?, active: Bool) {
        #expect(
            !AppActivation.shouldReturnFocusAfterPrompt(
                previousProcessID: previous, appIsActive: active, appProcessID: 7))
    }
}

@Suite("Alternative text drafter")
struct AlternativeTextDrafterTests {
    @Test func describesTheDocumentFromItsMetadata() throws {
        var config = codeConfig("let a = 1\nlet b = 2\n")
        config.metadata = SnapshotMetadata(filename: "Greeter.swift", title: "Trim names")
        let draft = try #require(AlternativeTextDrafter.draft(for: config))
        let lines = String(localized: "\(2) lines")
        #expect(draft.text.hasSuffix("\(lines), Greeter.swift: Trim names"))
        #expect(draft.text.contains("Swift"))
    }

    @Test(arguments: [Language.terminal, .diff, .plaintext, .python])
    func everyKindOfDocumentGetsADraft(language: Language) throws {
        var config = codeConfig("only line")
        config.language = language
        let draft = try #require(AlternativeTextDrafter.draft(for: config))
        #expect(draft.text.contains(String(localized: "\(1) lines")))
        #expect(!draft.text.contains("only line"), "A draft never quotes the source")
    }

    @Test func redactedAndFlaggedTextNeverEntersTheDraft() throws {
        var config = codeConfig("let b = \"\(token)\"\nlet c = 1")
        config.redactedLineRanges = [1...1]
        config.metadata = SnapshotMetadata(filename: "ok.swift", title: "Token \(token)")
        let draft = try #require(AlternativeTextDrafter.draft(for: config))
        #expect(!draft.text.contains(token))
        #expect(draft.text.contains("ok.swift"))
        #expect(!draft.text.contains(":"))
    }

    @Test func imagesAndEmptyDocumentsGetNoDraft() {
        #expect(AlternativeTextDrafter.draft(for: codeConfig("")) == nil)
        var image = codeConfig("hidden")
        image.foregroundImage = ImageReference(fileName: "a.png")
        #expect(AlternativeTextDrafter.draft(for: image) == nil)
    }

    @Test func overlongHeaderTextFallsBackToTheSummary() throws {
        var config = codeConfig("let a = 1")
        config.metadata = SnapshotMetadata(
            title: String(repeating: "x", count: SnapshotAltText.maximumLength + 1))
        let draft = try #require(AlternativeTextDrafter.draft(for: config))
        #expect(!draft.text.contains("xxx"))
    }
}
