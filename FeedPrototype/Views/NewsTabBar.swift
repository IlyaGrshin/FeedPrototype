import SwiftUI
import UIKit
import NewsFeed

/// The News prototype's tab bar: Telegram's own iOS 26 tab bar (`NewsTabBarView`, ported from
/// `TabBarComponent` with UIKit's liquid lens for the selection), because the system one can't be told when to
/// minimize (`tabBarMinimizeBehavior(.onScrollDown)` expands it again only back at the top, and
/// `UITabBar._setMinimized:` is restricted to Apple's apps). Minimized, it collapses into a 48pt circle with
/// the selected tab, as Telegram's bar does for its search; a tap on the circle expands it.
struct NewsTabBar<Item: Hashable>: View {
    struct Tab: Identifiable {
        let item: Item
        let title: String
        let image: UIImage
        /// Photos (the Settings avatar) keep their colors; glyphs take the tint.
        var isTemplate = true
        var badge: Int?

        var id: Item { item }
    }

    let tabs: [Tab]
    @Binding var selection: Item
    let isMinimized: Bool
    /// The minimized circle was tapped.
    var expand: () -> Void = {}

    /// Telegram's bar: 56pt items + 4pt inset each side.
    static var barHeight: CGFloat { NewsTabBarView.barHeight }
    /// From the screen's bottom edge to the bar's center line (expanded and minimized alike), as the system's.
    static var centerFromBottom: CGFloat { 52 }
    /// From the screen's bottom edge to the bar's bottom edge.
    static var bottomInset: CGFloat { centerFromBottom - barHeight / 2 }
    /// The space the bar takes at the bottom of the screen, from its top edge.
    static var height: CGFloat { bottomInset + barHeight }

    var body: some View {
        Representable(tabs: tabs, selection: $selection, isMinimized: isMinimized, expand: expand)
            .frame(height: Self.barHeight)
    }

    private struct Representable: UIViewRepresentable {
        let tabs: [Tab]
        @Binding var selection: Item
        let isMinimized: Bool
        let expand: () -> Void

        func makeUIView(context: Context) -> NewsTabBarView {
            let view = NewsTabBarView()
            update(view, animated: false)
            return view
        }

        func updateUIView(_ view: NewsTabBarView, context: Context) {
            update(view, animated: true)
        }

        private func update(_ view: NewsTabBarView, animated: Bool) {
            let selection = $selection
            view.select = { id in
                if let item = id.base as? Item { selection.wrappedValue = item }
            }
            view.expand = expand
            view.update(
                items: tabs.map { tab in
                    NewsTabBarView.Item(id: AnyHashable(tab.item), title: tab.title, image: tab.image, isTemplate: tab.isTemplate, badge: tab.badge.map(String.init))
                },
                selectedId: AnyHashable(self.selection),
                isMinimized: isMinimized,
                animated: animated
            )
        }
    }
}
