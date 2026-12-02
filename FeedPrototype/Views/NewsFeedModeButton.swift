import SwiftUI
import NewsFeed

/// The News bar's trailing button: toggles the feed between Compact and Expanded (it was the "…" menu, whose
/// other rows — Reload Feed, Mark All as Read — went with it). It shows the layout a tap switches to, the glyph
/// replaced by the symbol transition, and stays a plain SwiftUI `Button` so the bar draws it like its neighbors.
struct NewsFeedModeButton: View {
    let mode: NewsFeedMode
    var onSelectMode: @MainActor (NewsFeedMode) -> Void

    var body: some View {
        Button {
            onSelectMode(mode == .compact ? .expanded : .compact)
        } label: {
            // Despite the names, `arrow.down.left.and.arrow.up.right` points outward (expand) and
            // `arrow.up.right.and.arrow.down.left` inward (collapse).
            Image(systemName: mode == .compact ? "arrow.down.left.and.arrow.up.right" : "arrow.up.right.and.arrow.down.left")
                .contentTransition(.symbolEffect(.replace))
        }
        .accessibilityLabel(mode == .compact ? "Expanded" : "Compact")
    }
}
