import SwiftUI
import VitrineDomain
import VitrineRendering

/// The multi-size sheet's right rail: the total as a numeral and a bar, the output
/// settings, the pre-flight facts, and the one filled button.
struct MultiSizeExportRail: View {
    struct Fact: Identifiable, Equatable {
        let kind: CheckGlyph.Kind
        let text: String
        let id: String
    }

    let fileCount: Int
    /// The selected sizes' measured files, in wall order, once every one is measured.
    let measured: [Int]?
    @Binding var format: ExportFormat
    let folder: String?
    let filename: String?
    let facts: [Fact]
    let failureNote: String?
    let progress: (completed: Int, total: Int)?
    let isExporting: Bool
    let onChooseFolder: () -> Void
    let onExport: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            totals
            separator
            settings
            separator
            VStack(alignment: .leading, spacing: 8) {
                ForEach(facts) { FactRow(fact: $0) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("multi-size-facts")
            Spacer(minLength: VitrineTokens.Spacing.md)
            footer
        }
        .padding(.horizontal, 22)
        .padding(.top, 20)
        .padding(.bottom, 20)
    }

    private var separator: some View {
        Rectangle()
            .fill(VitrineTokens.Line.separator)
            .frame(height: 1)
            .padding(.vertical, 16)
            .accessibilityHidden(true)
    }

    // MARK: - Total

    private var totals: some View {
        let words = MultiSizeExportText.files(fileCount)
        let total = measured.map { $0.reduce(0, +) }
        let output = MultiSizeExportText.output(format: format, bytes: total)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: words.numeral)
                    .font(VitrineTokens.Typography.display(size: 48))
                Text(verbatim: words.word)
                    .font(VitrineTokens.Typography.display(size: 24))
            }
            .foregroundStyle(VitrineTokens.Text.primary)
            .lineLimit(1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: words.numeral + " " + words.word))
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("multi-size-file-count")
            MeasureText(text: Text(verbatim: output.shown), size: VitrineTokens.FontSize.body)
                .accessibilityLabel(Text(verbatim: output.spoken))
                .accessibilityIdentifier("multi-size-size-estimate")
            SizeShareBar(bytes: measured ?? [])
                .frame(height: 8)
                .padding(.top, 10)
                .accessibilityHidden(true)
        }
    }

    // MARK: - Output

    private var settings: some View {
        VStack(alignment: .leading, spacing: 14) {
            // The segments never wrap; a long label puts them under it instead.
            ViewThatFits(in: .horizontal) {
                row(Text("Format")) { formatPicker }
                VStack(alignment: .leading, spacing: 8) {
                    label(Text("Format"))
                    formatPicker
                }
            }
            row(Text("Folder")) {
                CaptionLink(
                    text: folder ?? String(localized: "Choose…"), help: Text("Choose a folder"),
                    spokenName: String(localized: "Folder"), identifier: "multi-size-folder",
                    action: isExporting ? nil : onChooseFolder
                )
                .font(VitrineTokens.Typography.measure(size: VitrineTokens.FontSize.subhead))
                .truncationMode(.head)
            }
            row(Text("Names")) {
                MeasureText(
                    text: Text(verbatim: filename ?? "—"), size: VitrineTokens.FontSize.subhead,
                    color: VitrineTokens.Text.tertiary
                )
                .truncationMode(.middle)
                .accessibilityIdentifier("multi-size-names")
            }
        }
    }

    private var formatPicker: some View {
        TokenSegmentedPicker(
            options: ExportFormat.availableCases.map { ($0, Text(verbatim: $0.displayName)) },
            selection: $format,
            optionIdentifiers: ExportFormat.availableCases.map {
                "multi-size-format-\($0.rawValue)"
            }
        )
        .fixedSize()
        .disabled(isExporting)
        .accessibilityLabel(Text("Format"))
    }

    private func label(_ text: Text) -> some View {
        text
            .font(.system(size: VitrineTokens.FontSize.subhead))
            .foregroundStyle(VitrineTokens.Text.secondary)
            .fixedSize()
            .accessibilityHidden(true)
    }

    private func row(_ text: Text, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: VitrineTokens.Spacing.sm) {
            label(text)
            Spacer(minLength: 0)
            content()
                .lineLimit(1)
        }
    }

    // MARK: - Action

    private var footer: some View {
        VStack(spacing: 10) {
            if let failureNote {
                Text(verbatim: failureNote)
                    .font(.system(size: VitrineTokens.FontSize.caption))
                    .foregroundStyle(VitrineTokens.Accent.destructiveText)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let progress {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    MeasureText(text: Text(verbatim: "\(progress.completed)/\(progress.total)"))
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("multi-size-progress")
            }
            GradientCTAButton(fillsWidth: true, verticalPadding: 12) {
                Text(verbatim: MultiSizeExportText.exportTitle(fileCount))
                Text(verbatim: "⌘⏎")
                    .font(VitrineTokens.Typography.measure(size: VitrineTokens.FontSize.caption))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(.white.opacity(0.45), lineWidth: Brand.Stroke.hairline)
                    )
                    .accessibilityHidden(true)
            } action: {
                onExport()
            }
            .disabled(fileCount == 0 || isExporting)
            .keyboardShortcut(.return, modifiers: .command)
            .accessibilityIdentifier("multi-size-export-confirm")
            OutlineButton(title: Text("Cancel"), fillsWidth: true, action: onCancel)
                .disabled(isExporting)
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("multi-size-cancel")
        }
    }
}

/// Each selected size's share of the total in wall order, fading by place.
private struct SizeShareBar: View {
    let bytes: [Int]

    var body: some View {
        GeometryReader { proxy in
            let total = CGFloat(bytes.reduce(0, +))
            let gaps = CGFloat(max(bytes.count - 1, 0)) * 2
            HStack(spacing: 2) {
                if total > 0 {
                    ForEach(Array(bytes.enumerated()), id: \.offset) { index, size in
                        Rectangle()
                            .fill(
                                VitrineTokens.Text.primary.opacity(
                                    max(1 - Double(index) * 0.13, 0.3))
                            )
                            .frame(width: max((proxy.size.width - gaps) * CGFloat(size) / total, 1))
                    }
                } else {
                    Rectangle().fill(VitrineTokens.Line.separator)
                }
            }
        }
        .clipShape(Capsule())
    }
}

private struct FactRow: View {
    let fact: MultiSizeExportRail.Fact

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            CheckGlyph(kind: fact.kind).frame(width: 16)
            Text(verbatim: fact.text)
                .font(.system(size: VitrineTokens.FontSize.subhead))
                .foregroundStyle(VitrineTokens.Text.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(fact.id)
    }
}

/// The sheet's words, apart from the view so they can be tested.
enum MultiSizeExportText {
    /// "6 files", split so the numeral can be drawn larger than the word.
    static func files(_ count: Int, bundle: Bundle = .main) -> (numeral: String, word: String) {
        let numeral = count.formatted()
        let phrase = String(localized: "\(count) files", bundle: bundle)
        guard let range = phrase.range(of: numeral) else { return (numeral, phrase) }
        var word = phrase
        word.removeSubrange(range)
        return (numeral, word.trimmingCharacters(in: .whitespaces))
    }

    static func exportTitle(_ count: Int, bundle: Bundle = .main) -> String {
        count == 0
            ? String(localized: "Export", bundle: bundle)
            : String(localized: "Export \(count) sizes", bundle: bundle)
    }

    /// "~1.3 MB · PNG 1×" once every selected size is measured, the format alone before.
    static func output(
        format: ExportFormat, bytes: Int?, bundle: Bundle = .main
    ) -> (shown: String, spoken: String) {
        let name = ExportOutputLabel.format(format, scale: 1)
        guard let bytes else { return (name, name) }
        return (
            ExportSizeEstimate.shown(bytes) + " · " + name,
            ExportSizeEstimate.spoken(bytes, bundle: bundle) + ", " + name
        )
    }

    /// "All at one scale · 10%".
    static func scale(_ scale: CGFloat, bundle: Bundle = .main) -> String {
        let percent = Double(max(scale, 0)).formatted(.percent.precision(.fractionLength(0)))
        return String(localized: "All at one scale · \(percent)", bundle: bundle)
    }

    /// The first file's name, with an ellipsis when more follow.
    static func filename(first: String?, count: Int) -> String? {
        guard let first else { return nil }
        return count > 1 ? first + " …" : first
    }
}
