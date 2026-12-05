import SwiftUI

/// The scene on show between its dimmed neighbours, with the clock, the scene count and
/// the countdown to the next scene beside it.
struct ComparisonBoardPresenterView: View {
    let presenter: ComparisonBoardPresenter

    @ReducesMotion private var reduceMotion

    private static let padding: CGFloat = 28
    private static let gap: CGFloat = 22
    private static let infoWidth: CGFloat = 196
    /// The selection outline sits this far outside the scene.
    private static let outlineInset: CGFloat = 4

    var body: some View {
        GeometryReader { proxy in
            let layout = Self.layout(
                in: CGSize(
                    width: proxy.size.width - Self.padding * 2 - Self.infoWidth - Self.gap * 3
                        - Self.outlineInset * 2,
                    height: proxy.size.height - Self.padding * 2 - Self.outlineInset * 2),
                aspect: presenter.current.map { CGFloat($0.image.width) / CGFloat($0.image.height) }
                    ?? 1)
            HStack(spacing: Self.gap) {
                neighbor(presenter.previous, size: layout.neighbor)
                currentScene(size: layout.current)
                neighbor(presenter.next, size: layout.neighbor)
                // Its own view, so the once-a-second clock leaves the images alone.
                PresenterInfo(presenter: presenter)
                    .frame(width: Self.infoWidth, alignment: .trailing)
            }
            .padding(Self.padding)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .background(VitrineTokens.Surface.stage)
        .tint(VitrineTokens.Accent.systemText)
        .task(id: presenter.isPlaying) { await drive() }
        .onChange(of: presenter.index) {
            if let name = presenter.current?.name {
                AccessibilityNotification.Announcement(name).post()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("comparison-presenter")
    }

    /// The largest scene that fits `free` beside its two neighbours. Neighbours sit at half
    /// its size and shrink to a quarter before the scene gives up height it could fill.
    static func layout(in free: CGSize, aspect: CGFloat) -> (current: CGSize, neighbor: CGSize) {
        guard free.width > 0, free.height > 0, aspect.isFinite, aspect > 0 else {
            return (.zero, .zero)
        }
        let tallest = free.height * aspect
        let scale = min(max((free.width / tallest - 1) / 2, 0.25), 0.5)
        let width = max(1, min(tallest, free.width / (1 + 2 * scale)))
        let current = CGSize(width: width, height: width / aspect)
        return (current, CGSize(width: current.width * scale, height: current.height * scale))
    }

    private func currentScene(size: CGSize) -> some View {
        ZStack {
            if let slide = presenter.current {
                image(of: slide, interpolation: .high)
                    .id(slide.id)
                    .transition(.opacity)
                    .accessibilityElement()
                    .accessibilityLabel(Text(verbatim: slide.name))
                    .accessibilityAddTraits(.isImage)
                    .accessibilityIdentifier("comparison-presenter-scene")
            }
        }
        .frame(width: size.width, height: size.height)
        .padding(Self.outlineInset)
        .overlay(
            RoundedRectangle(cornerRadius: VitrineTokens.Radius.sm + Self.outlineInset)
                .strokeBorder(VitrineTokens.Chrome.selectionInk, lineWidth: 2.5)
        )
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: presenter.index)
    }

    private func neighbor(_ slide: ComparisonBoardPresenter.Slide?, size: CGSize) -> some View {
        ZStack {
            if let slide {
                image(of: slide, interpolation: .medium)
                    .opacity(0.45)
            }
        }
        .frame(width: size.width, height: size.height)
        .accessibilityHidden(true)
    }

    private func image(
        of slide: ComparisonBoardPresenter.Slide, interpolation: Image.Interpolation
    ) -> some View {
        Image(decorative: slide.image, scale: 1)
            .resizable()
            .interpolation(interpolation)
            .clipShape(RoundedRectangle(cornerRadius: VitrineTokens.Radius.sm))
    }

    static func clockText(seconds: Int) -> String {
        let duration = Duration.seconds(seconds)
        return seconds < 3600
            ? duration.formatted(.time(pattern: .minuteSecond(padMinuteToLength: 2)))
            : duration.formatted(.time(pattern: .hourMinuteSecond))
    }

    /// Wakes the presenter while it plays, only when the clock or the countdown changes;
    /// a late wake-up never stretches a scene.
    private func drive() async {
        while presenter.isPlaying, !Task.isCancelled {
            try? await Task.sleep(for: presenter.timeUntilNextChange)
            presenter.advance()
        }
    }
}

/// The clock, the scene count with the countdown, and the playback controls.
private struct PresenterInfo: View {
    let presenter: ComparisonBoardPresenter

    var body: some View {
        VStack(alignment: .trailing, spacing: VitrineTokens.Spacing.xs) {
            // The window's only visible title; its title bar is hidden.
            TokenGroupLabel(title: Text("Presenter"))
                .accessibilityHidden(true)
            MeasureText(
                text: Text(
                    verbatim: ComparisonBoardPresenterView.clockText(
                        seconds: presenter.clockSeconds)),
                size: 42, weight: .medium, color: VitrineTokens.Text.primary
            )
            .tracking(-1.2)
            .minimumScaleFactor(0.6)
            .accessibilityLabel("Elapsed time")
            .accessibilityValue(
                Text(Duration.seconds(presenter.clockSeconds).formatted(.units(width: .wide)))
            )
            .accessibilityIdentifier("comparison-presenter-clock")
            Text(verbatim: statusText)
                .font(.system(size: VitrineTokens.FontSize.body))
                .foregroundStyle(VitrineTokens.Text.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("comparison-presenter-status")
            controls
                .padding(.top, VitrineTokens.Spacing.sm)
        }
    }

    private var controls: some View {
        HStack(spacing: VitrineTokens.Spacing.xs) {
            GlassIconButton(systemImage: "backward.end.fill") { presenter.step(by: -1) }
                .disabled(presenter.previous == nil)
                .keyboardShortcut(.leftArrow, modifiers: [])
                .help("Previous scene")
                .accessibilityLabel("Previous scene")
                .accessibilityIdentifier("comparison-presenter-previous")
            GradientCTAButton {
                Image(systemName: presenter.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 12)
                // Both labels hold the width, so the button never jumps when it flips.
                ZStack {
                    Text("Pause").opacity(presenter.isPlaying ? 1 : 0)
                    Text("Play").opacity(presenter.isPlaying ? 0 : 1)
                }
                .accessibilityHidden(true)
            } action: {
                presenter.togglePlayback()
            }
            .keyboardShortcut(.space, modifiers: [])
            .accessibilityLabel(presenter.isPlaying ? Text("Pause") : Text("Play"))
            .accessibilityIdentifier("comparison-presenter-play")
            GlassIconButton(systemImage: "forward.end.fill") { presenter.step(by: 1) }
                .disabled(presenter.next == nil)
                .keyboardShortcut(.rightArrow, modifiers: [])
                .help("Next scene")
                .accessibilityLabel("Next scene")
                .accessibilityIdentifier("comparison-presenter-next")
        }
    }

    /// One catalog key per variant, so translators can reorder the whole line.
    private var statusText: String {
        let scene = presenter.index + 1
        let count = presenter.slides.count
        guard let seconds = presenter.secondsUntilNext else {
            return String(localized: "Scene \(scene) of \(count)")
        }
        return presenter.isPlaying
            ? String(localized: "Scene \(scene) of \(count) · next in \(seconds) s")
            : String(localized: "Scene \(scene) of \(count) · Paused")
    }
}
