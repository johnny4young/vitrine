import VitrineDomain

extension ExportPreset {
    /// The destinations with a frame of their own: the sizes multi-size export writes.
    public static let fixedSizes = all.filter { $0.sizing.fixedSize != nil }

    /// Applies destination guidance without changing the user's source content, and
    /// settles the focal point this size keeps in view.
    public func apply(to config: inout SnapshotConfig) {
        config.padding = SettingsDefaults.clampPadding(padding)
        if let background {
            config.background = background
        }
        config.focus(on: id)
    }

    /// Whether the app render configuration matches this preset's presentation values.
    public func matches(_ config: SnapshotConfig) -> Bool {
        guard config.padding == SettingsDefaults.clampPadding(padding) else { return false }
        if let background, config.background != background { return false }
        return true
    }
}
