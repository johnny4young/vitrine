import SwiftUI

/// Each hunk header's drawn geometry by the hunk's 1-based position, so the editor can lay
/// its include checkbox over the header. Reported only while the canvas picks hunks in place.
public struct DiffHunkHeaderFramesKey: PreferenceKey {
    public static let defaultValue: [Int: DiffLineGeometry] = [:]
    public static func reduce(
        value: inout [Int: DiffLineGeometry], nextValue: () -> [Int: DiffLineGeometry]
    ) {
        value.merge(nextValue()) { $0.merging($1) }
    }
}

extension View {
    /// Reports this view's bounds as `part` of hunk header `row`'s geometry, when `headers`
    /// (hunk positions by header row) names it.
    @ViewBuilder
    func reportingHunkHeader(
        _ part: WritableKeyPath<DiffLineGeometry, Anchor<CGRect>?> = \.row, row: Int,
        headers: [Int: Int]
    ) -> some View {
        if let position = headers[row] {
            transformAnchorPreference(key: DiffHunkHeaderFramesKey.self, value: .bounds) {
                value, anchor in
                value[position, default: DiffLineGeometry()][keyPath: part] = anchor
            }
        } else {
            self
        }
    }
}
