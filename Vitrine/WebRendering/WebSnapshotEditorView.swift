import AppKit
import SwiftUI
import VitrineRendering

/// The Web Snapshot composer: a live preview beside an inspector that
/// switches between **URL** capture and **HTML** rendering, with copy / save / share
/// export in a glass toolbar.
///
/// Both paths are local: HTML renders in an offscreen `WKWebView` with remote
/// subresources blocked, and a URL is loaded on this Mac and rasterized on-device —
/// there is no remote render service. URL capture additionally reaches the network, so
/// the first attempt presents the privacy disclosure (`WebPrivacyDisclosureView`) and
/// only proceeds once the user confirms; a build without network client access skips
/// it and the capture fails with an explanation.
///
/// The view is organized across focused extensions in sibling files —
/// `WebSnapshotEditorView+Toolbar`, `+Preview`, `+Inspector`, and `+Actions` — that
/// share this type's stored state, so those properties are module-internal rather than
/// `private`; nothing outside this type references them.
struct WebSnapshotEditorView: View {
    @Bindable var model: WebSnapshotModel
    let environment: AppEnvironment
    let feedback: FeedbackDisplay
    let presentation: WebSnapshotPresentation

    var settings: AppSettings { environment.appSettings }

    enum PendingDisclosureAction: Equatable {
        case capture
        case signIn(URL)

        /// The action the disclosure was opened for, once: a repeated confirm before the sheet
        /// closes finds none and must not start a capture nobody asked for.
        static func take(_ pending: inout Self?) -> Self? {
            defer { pending = nil }
            return pending
        }
    }

    @State var showDisclosure = false
    @State var pendingDisclosureAction: PendingDisclosureAction?
    @State var showsURLCaptureExplanation = false
    /// Which captured viewport the big preview is showing (the highlighted filmstrip
    /// tile) in a multi-resolution batch.
    @State var previewedKind: WebSnapshotConfig.ViewportPreset.Kind?
    @State var exportTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    previewStage
                    resultsFilmstrip
                }
                inspector
                    .frame(width: 340)
            }
        }
        // Merge the toolbar into the title bar so the title sits in the traffic-light row
        // (the editor pattern): extending into the top safe area pulls the glass
        // toolbar to the window edge, with the traffic lights floating over its leading 86 pt.
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 900, minHeight: 580)
        .onChange(of: model.results.map(\.id)) {
            // A multi-size batch defaults to the composite board (previewedKind == nil);
            // a single capture selects its one viewport.
            previewedKind = model.results.count > 1 ? nil : model.results.first?.kind
        }
        // A prefilled URL (from quick capture) captures itself rather than stranding the
        // user on a static form: `onAppear` covers a freshly opened window, `onChange`
        // covers a reused window prefilled while already on screen.
        .onAppear { autoCaptureIfPending() }
        .onDisappear {
            exportTask?.cancel()
            exportTask = nil
        }
        .onChange(of: model.pendingAutoCapture) { _, pending in
            if pending { autoCaptureIfPending() }
        }
        .background(VitrineTokens.Surface.window)
        .tint(VitrineTokens.Accent.systemText)
        .sheet(isPresented: $showDisclosure) {
            WebPrivacyDisclosureView(
                onConfirm: {
                    guard let action = PendingDisclosureAction.take(&pendingDisclosureAction)
                    else { return }
                    // Record consent and proceed with the capture or sign-in the user asked for.
                    // Route capture back through `attemptCapture` so its re-entrancy guard covers
                    // double-confirm before the sheet dismisses.
                    settings.webCapture.consentGiven = true
                    showDisclosure = false
                    switch action {
                    case .capture:
                        attemptCapture()
                    case .signIn(let url):
                        presentation.showSignIn(
                            for: url, allowsLoopback: settings.webCapture.allowsLoopbackCapture)
                    }
                },
                onCancel: {
                    pendingDisclosureAction = nil
                    showDisclosure = false
                }
            )
            // The disclosure card already pads itself (Brand.Spacing.xl) over its own
            // background; no extra outer padding, which would double the inset.
        }
        .environment(\.surfaceAppearance, settings.surfaceAppearance)
    }

    var hasResult: Bool { model.renderedAsset != nil }

    /// Wraps a rendered asset's `CGImage` in an `NSImage` at its pixel size, for the
    /// preview, the filmstrip tiles, and the share sheet.
    func nsImage(from asset: RenderedAsset) -> NSImage {
        NSImage(
            cgImage: asset.cgImage,
            size: NSSize(width: asset.cgImage.width, height: asset.cgImage.height))
    }
}
