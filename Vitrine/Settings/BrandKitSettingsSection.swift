import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VitrineDomain
import VitrineRendering

/// Brand Kit controls for the Brand Kit settings pane.
///
/// Keeping the PRO-gated Brand Kit flow in its own section keeps the main Style pane
/// focused on layout and preview composition, while this view owns the paywall,
/// logo-import error, and Brand Kit bindings.
struct BrandKitSettingsSection: View {
    @Bindable var brandKit: BrandKitStore
    var entitlements: Entitlements

    /// True while the Brand Kit upsell's paywall sheet is presented.
    @State private var showingPaywall = false

    /// True when the last brand-kit logo pick failed to import.
    @State private var logoImportFailed = false

    /// Logo metadata/hash/decode work runs away from the main actor and is cancelled with the
    /// settings section so a dismissed picker result cannot update a stale view.
    @State private var isImportingLogo = false
    @State private var logoImportTask: Task<Void, Never>?

    #if !VITRINE_DIRECT_DOWNLOAD
        @State private var isRestoring = false
        @State private var restoreMessage: String?
    #endif

    var body: some View {
        Group {
            if entitlements.isUnlocked(.brandKit) {
                controls
            } else {
                upsell
            }
        }
        // Keep presentation alive if a partially persisted activation changes cached PRO.
        .sheet(isPresented: $showingPaywall) {
            PaywallSheet(feature: .brandKit, entitlements: entitlements)
        }
    }

    private var controls: some View {
        TokenGroup(title: Text("Brand Kit")) {
            TokenRow(
                label: Text("Apply to captures"),
                caption: Text("Adds your mark to every exported image")
            ) {
                Toggle("Apply to captures", isOn: $brandKit.isEnabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .accessibilityIdentifier("brand-kit-enabled-toggle")
            }
            TokenRow(label: Text("Logo"), caption: Text("Shown small in the chosen corner")) {
                logoControl
            }
            TokenRow(label: Text("Handle")) {
                TokenTextField(prompt: Text(verbatim: "@jane"), text: handle)
                    .accessibilityLabel("Handle")
                    .accessibilityIdentifier("brand-kit-handle-field")
            }
            TokenRow(label: Text("Project")) {
                TokenTextField(prompt: Text(verbatim: "vitrine"), text: project)
                    .accessibilityLabel("Project")
                    .accessibilityIdentifier("brand-kit-project-field")
            }
            TokenRow(
                label: Text("Link"),
                caption: Text("Adds a scannable QR chip to the mark. Generated on-device.")
            ) {
                TokenTextField(prompt: Text(verbatim: "https://example.com/you"), text: linkURL)
                    .accessibilityLabel("Link")
                    .accessibilityIdentifier("brand-kit-link-field")
            }
            TokenRow(label: Text("Accent"), caption: Text("Tints the mark's text")) {
                HStack(spacing: 8) {
                    // A way back to the legible default — the model's `nil` accent.
                    if brandKit.brandKit.accent != nil {
                        Button("Reset") { brandKit.brandKit.accent = nil }
                            .buttonStyle(.plain)
                            .foregroundStyle(VitrineTokens.Accent.systemText)
                            .plainFocusRing(cornerRadius: VitrineTokens.Radius.sm, padding: 3)
                            .accessibilityLabel("Reset brand accent color")
                            .accessibilityIdentifier("brand-kit-accent-reset")
                    }
                    ColorPicker("Accent", selection: accent, supportsOpacity: false)
                        .labelsHidden()
                        .accessibilityLabel("Brand accent color")
                        .accessibilityIdentifier("brand-kit-accent-picker")
                }
            }
            TokenRow(
                label: Text("Placement"),
                caption: brandKit.brandKit.placement == .free
                    ? Text(
                        "Drag the mark in the Style pane preview, or in an editor, to place it anywhere."
                    )
                    : nil
            ) {
                Picker("Placement", selection: placement) {
                    ForEach(Watermark.Placement.allCases, id: \.self) { placement in
                        Text(placement.label).tag(placement)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .accessibilityLabel("Placement")
                .accessibilityIdentifier("brand-kit-placement-picker")
            }
        }
        .accessibilityIdentifier("settings-brand-kit-controls")
    }

    /// The logo thumbnail (when set) plus Choose/Replace and Remove actions.
    @ViewBuilder private var logoControl: some View {
        HStack(spacing: 8) {
            if let logo = brandKit.logoImage {
                Image(nsImage: logo)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 26, height: 26)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(
                                VitrineTokens.Line.border, lineWidth: Brand.Stroke.hairline)
                    )
                    .accessibilityHidden(true)
                Button("Remove") {
                    brandKit.removeLogo()
                    logoImportFailed = false
                }
                .buttonStyle(.plain)
                .foregroundStyle(VitrineTokens.Text.secondary)
                .plainFocusRing(cornerRadius: VitrineTokens.Radius.sm, padding: 3)
                .accessibilityLabel("Remove logo")
                .accessibilityIdentifier("brand-kit-remove-logo-button")
            }
            Button(action: pickLogo) {
                if isImportingLogo {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Importing logo")
                } else {
                    Text(brandKit.logoImage == nil ? "Choose…" : "Replace…")
                }
            }
            .neutralBorderedButtonStyle()
            .disabled(isImportingLogo)
            .accessibilityIdentifier("brand-kit-choose-logo-button")
            if logoImportFailed {
                Text("Couldn't load that image")
                    .font(.system(size: VitrineTokens.FontSize.caption))
                    .foregroundStyle(.red)
            }
        }
        .onDisappear {
            logoImportTask?.cancel()
            logoImportTask = nil
            isImportingLogo = false
        }
    }

    /// The locked state: a crown + PRO badge, a preview of what the kit draws, what it
    /// covers, and an unlock button that presents the shared `PaywallSheet`.
    private var upsell: some View {
        TokenGroup(title: Text("Brand Kit")) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "crown.fill")
                        .foregroundStyle(VitrineTokens.Accent.systemText)
                        .accessibilityHidden(true)
                    Text("Brand Kit")
                        .font(.system(size: VitrineTokens.FontSize.body, weight: .semibold))
                        .foregroundStyle(VitrineTokens.Text.primary)
                    ProBadge()
                }
                BrandKitLockedPreviewImage()
                Text("Your logo, handle and QR chip on captures and carousel slides.")
                    .font(.system(size: VitrineTokens.FontSize.subhead))
                    .foregroundStyle(VitrineTokens.Text.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: VitrineTokens.Spacing.xs) {
                    Button {
                        showingPaywall = true
                    } label: {
                        Text("Unlock Vitrine PRO")
                    }
                    .accentProminentButtonStyle()
                    .accessibilityIdentifier("brand-kit-unlock-button")
                    #if !VITRINE_DIRECT_DOWNLOAD
                        RestorePurchasesButton(
                            entitlements: entitlements, isWorking: $isRestoring,
                            notice: $restoreMessage
                        )
                        .neutralBorderedButtonStyle()
                        .accessibilityIdentifier("brand-kit-restore-button")
                    #endif
                }
                #if !VITRINE_DIRECT_DOWNLOAD
                    if let restoreMessage {
                        Text(verbatim: restoreMessage)
                            .font(.system(size: VitrineTokens.FontSize.caption))
                            .foregroundStyle(VitrineTokens.Text.secondary)
                    }
                #endif
            }
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityContainerIdentifier("settings-brand-kit-upsell")
    }

    /// Picks a logo image through an open panel and imports it into the container,
    /// reusing the same content-addressed image store the backgrounds use.
    private func pickLogo() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.message = String(localized: "Choose a logo image for your brand kit.")
        panel.prompt = String(localized: "Choose")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        logoImportTask?.cancel()
        isImportingLogo = true
        logoImportFailed = false
        logoImportTask = Task {
            defer {
                logoImportTask = nil
                isImportingLogo = false
            }
            let imported = await brandKit.importLogo(from: url)
            guard !Task.isCancelled else { return }
            logoImportFailed = !imported
        }
    }

    // Bindings into the injected Brand Kit graph; mutating a field reassigns the
    // whole value, so the store persists and every consumer refreshes.
    private var handle: Binding<String> {
        Binding(get: { brandKit.brandKit.handle }, set: { brandKit.brandKit.handle = $0 })
    }

    private var linkURL: Binding<String> {
        Binding(get: { brandKit.brandKit.linkURL }, set: { brandKit.brandKit.linkURL = $0 })
    }

    private var project: Binding<String> {
        Binding(get: { brandKit.brandKit.project }, set: { brandKit.brandKit.project = $0 })
    }

    private var accent: Binding<Color> {
        Binding(
            get: { brandKit.brandKit.accent?.color ?? .white },
            set: { brandKit.brandKit.accent = RGBAColor($0) })
    }

    private var placement: Binding<Watermark.Placement> {
        Binding(get: { brandKit.brandKit.placement }, set: { brandKit.brandKit.placement = $0 })
    }
}

/// A fixed sample mark drawn by the real renderer, so the locked pane shows what the kit
/// produces. It never reaches `BrandKitStore`, so a free export stays unbranded.
enum BrandKitLockedPreview {
    // Tall enough that the corner mark clears the code window, as it does on a real capture.
    static let canvasSize = CGSize(width: 480, height: 256)

    static var config: SnapshotConfig {
        var config = SnapshotConfig(
            code: "let greeting = \"Hello, world!\"\nprint(greeting)",
            language: .swift)
        config.fontSize = 12
        config.watermark = Watermark(
            text: String(localized: "@yourhandle · your-project"),
            logoImage: NSImage(
                systemSymbolName: "seal.fill", accessibilityDescription: nil
            )?
            .withSymbolConfiguration(.init(paletteColors: [.white])),
            logoIdentity: "locked-preview-logo",
            tint: RGBAColor(red: 1, green: 0.83, blue: 0.47, opacity: 1),
            placement: .bottomTrailing,
            qrImage: QRCodeGenerator.image(for: "https://example.com/you").map { code in
                NSImage(cgImage: code, size: NSSize(width: code.width, height: code.height))
            },
            qrIdentity: "locked-preview-link")
        return config
    }

    /// Rendered once: the sample takes no user input, the renderer no appearance, and the
    /// app's language is fixed for a launch.
    static let image = render()

    static func render() -> NSImage? {
        ExportManager.renderNSImage(config, scale: 2, fixedSize: canvasSize, budget: .preview)
    }
}

private struct BrandKitLockedPreviewImage: View {
    var body: some View {
        ZStack {
            if let image = BrandKitLockedPreview.image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
            }
        }
        .frame(maxWidth: .infinity)
        .aspectRatio(
            BrandKitLockedPreview.canvasSize.width / BrandKitLockedPreview.canvasSize.height,
            contentMode: .fit
        )
        .clipShape(RoundedRectangle(cornerRadius: Brand.Radius.md, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel("Sample capture with a Brand Kit mark")
        .accessibilityAddTraits(.isImage)
        .accessibilityIdentifier("brand-kit-locked-preview")
    }
}

/// The top-level Brand Kit settings pane: the Brand Kit controls (or PRO upsell)
/// in the standard pane chrome, surfaced as its own sidebar row so the headline PRO
/// capability is visible instead of buried inside a Style sub-tab.
struct BrandKitSettingsView: View {
    var brandKit: BrandKitStore
    var entitlements: Entitlements

    var body: some View {
        SettingsPaneScroll {
            BrandKitSettingsSection(brandKit: brandKit, entitlements: entitlements)
        }
        .accessibilityIdentifier("settings-brandkit-pane")
    }
}
