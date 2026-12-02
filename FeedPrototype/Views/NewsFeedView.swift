import SwiftUI
import UIKit
import NewsFeed

/// Telegram's News tab (from screenshots of the app): the feed of the channels' posts, "For you" or
/// "Added", compact like the chat list or expanded like a channel. The feed is `NewsFeedNode` (Display's
/// `ListView`, package `NewsFeed`), both feeds as pages a horizontal swipe moves between; the search field (`NewsFeedSearchBar`, UIKit, the chat list's look) rides
/// on the list's first row so it scrolls away with the posts. Activated, it moves up into the bar's place
/// (the screen hides the bar and the tab bar) and the feed below it shows the matching posts, in the same
/// format. The query never enters SwiftUI: the field hands each edit to the coordinator, which filters and
/// updates the node directly, as Telegram's search bar feeds its search.
struct NewsFeedView: View {
    /// The feed on screen; a swipe to the other one sets it.
    @Binding var feed: MockNewsFeed.Feed
    var mix: NewsFeedMix
    var mode: NewsFeedMode
    /// Each change plays the feed's refresh.
    var refreshes = 0
    @Binding var isSearchActive: Bool
    /// The screen's tab bar (`NewsTabBar`) the posts scroll under, and whether it's minimized.
    var tabBarHeight: CGFloat = 0
    var isTabBarMinimized = false
    /// The feed started scrolling up (`true`) or down.
    var onScrollDirectionChange: (Bool) -> Void = { _ in }

    var body: some View {
        NewsFeedNodeRepresentable(
            feed: feed, pages: MockNewsFeed.Feed.allCases.map { MockNewsFeed.posts($0, mix: mix) }, mode: mode, refreshes: refreshes,
            tabBarHeight: tabBarHeight, isTabBarMinimized: isTabBarMinimized,
            onFeedSwiped: { feed = $0 },
            onSearchActiveChange: { isActive in
                withAnimation(.spring(duration: 0.4)) { isSearchActive = isActive }
            },
            onScrollDirectionChange: onScrollDirectionChange
        )
        .ignoresSafeArea()
    }
}

/// Hosts `NewsFeedNode`'s view. It ignores the safe area so the posts scroll under the toolbar and the
/// tab bar, whose heights reach the node as its UIKit safe area. The node lives in the coordinator.
private struct NewsFeedNodeRepresentable: UIViewRepresentable {
    let feed: MockNewsFeed.Feed
    /// Every feed's posts (`MockNewsFeed.Feed.allCases`' order), unfiltered: the coordinator applies the query.
    let pages: [[NewsFeedPost]]
    let mode: NewsFeedMode
    let refreshes: Int
    let tabBarHeight: CGFloat
    let isTabBarMinimized: Bool
    var onFeedSwiped: (MockNewsFeed.Feed) -> Void
    var onSearchActiveChange: (Bool) -> Void
    var onScrollDirectionChange: (Bool) -> Void

    /// Below the bar, as in the chat list (`ChatListScreen`'s header: 4pt, then the 44pt field).
    private static let searchTopInset: CGFloat = 4
    private static let searchHeight: CGFloat = 44
    /// `-newsCashtag` opens its sheet once, though the feed's view may be made again.
    @MainActor private static var didOpenDebugCashtag = false

    @MainActor
    final class Coordinator {
        var node: NewsFeedNode?
        let searchBar = NewsFeedSearchBar()
        var mode: NewsFeedMode = .compact
        var feed: MockNewsFeed.Feed = .forYou
        var refreshes = 0
        var pages: [[NewsFeedPost]] = []
        var query = ""

        /// The feeds' posts matching the query, straight into the node (the search keeps to the page on
        /// screen: the pages don't move while it's open).
        func applyPosts(animated: Bool, refreshing: Bool = false) {
            let pages = query.isEmpty ? self.pages : self.pages.map { posts in
                posts.filter { post in
                    [post.channel.title, post.title ?? "", post.text].contains { $0.localizedCaseInsensitiveContains(query) }
                }
            }
            let selectedPage = MockNewsFeed.Feed.allCases.firstIndex(of: feed) ?? 0
            node?.update(pages: pages, selectedPage: selectedPage, mode: mode, animated: animated, refreshing: refreshing)
        }

        /// A tapped cashtag opens its search in a sheet, over whatever is presented now.
        func openCashtag(_ cashtag: String) {
            var responder: UIResponder? = node?.view
            while let next = responder, !(next is UIViewController) {
                responder = next.next
            }
            guard var presenter = responder as? UIViewController else { return }
            while let presented = presenter.presentedViewController {
                presenter = presented
            }
            presenter.present(CashtagSearchController(cashtag: cashtag, mode: mode), animated: true)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let coordinator = context.coordinator
        let searchBar = coordinator.searchBar
        let node = NewsFeedNode(pageCount: MockNewsFeed.Feed.allCases.count, searchView: searchBar, searchHeight: Self.searchHeight, searchTopInset: Self.searchTopInset)
        node.topInsetAdjustment = -6
        node.tabBarCenterFromBottom = NewsTabBar<Int>.centerFromBottom
        node.setTabBar(height: tabBarHeight, isMinimized: isTabBarMinimized)
        node.scrollDirectionChanged = { [onScrollDirectionChange] isUp in onScrollDirectionChange(isUp) }
        coordinator.node = node
        coordinator.feed = feed
        coordinator.refreshes = refreshes
        coordinator.pages = pages
        coordinator.mode = mode
        coordinator.applyPosts(animated: false)
        searchBar.textChanged = { [weak coordinator] query in
            coordinator?.query = query
            coordinator?.applyPosts(animated: true)
        }
        // The node moves the field first (it's UIKit, laid out at once), then the screen hides its bars.
        searchBar.activeChanged = { [weak coordinator, onSearchActiveChange] isActive in
            coordinator?.node?.setSearchActive(isActive)
            onSearchActiveChange(isActive)
        }
        // The node has already moved to the page: the coordinator takes it as the feed on screen before
        // the screen's state comes back with it, so that doesn't slide it again.
        node.selectedPageChanged = { [weak coordinator, onFeedSwiped] index in
            let feed = MockNewsFeed.Feed.allCases[index]
            coordinator?.feed = feed
            onFeedSwiped(feed)
        }
        node.openCashtag = { [weak coordinator] cashtag in
            MainActor.assumeIsolated {
                coordinator?.openCashtag(cashtag)
            }
        }
        // `-newsFeedSearch query` opens the search with a query.
        if let query = UserDefaults.standard.string(forKey: "newsFeedSearch") {
            Task { @MainActor [weak searchBar] in
                try? await Task.sleep(for: .seconds(1))
                searchBar?.setText(query)
            }
        }
        // `-newsCashtag GRAM` opens the $GRAM search a second after the feed appears.
        if let cashtag = UserDefaults.standard.string(forKey: "newsCashtag"), !Self.didOpenDebugCashtag {
            Self.didOpenDebugCashtag = true
            Task { @MainActor [weak coordinator] in
                try? await Task.sleep(for: .seconds(1))
                coordinator?.openCashtag("$" + cashtag.uppercased())
            }
        }
        // `-newsFeedScroll N` scrolls the feed by N points a second after it appears.
        // `-newsFeedShowMore id` opens that post's text at once.
        if let id = UserDefaults.standard.string(forKey: "newsFeedShowMore") {
            Task { @MainActor [weak node] in
                try? await Task.sleep(for: .seconds(0.5))
                node?.debugShowMore(id: id)
            }
        }
        // `-newsFeedScroll "900,-300"` scrolls by each distance in turn, 1.5 s apart.
        let distances = (UserDefaults.standard.string(forKey: "newsFeedScroll") ?? "").split(separator: ",").compactMap { Double($0) }
        if !distances.isEmpty {
            Task { @MainActor [weak node] in
                for distance in distances {
                    try? await Task.sleep(for: .seconds(1.5))
                    node?.debugScroll(by: distance)
                }
            }
        }
        return node.view
    }

    func updateUIView(_ view: UIView, context: Context) {
        let coordinator = context.coordinator
        coordinator.searchBar.activeChanged = { [weak coordinator, onSearchActiveChange] isActive in
            coordinator?.node?.setSearchActive(isActive)
            onSearchActiveChange(isActive)
        }
        let refreshing = coordinator.refreshes != refreshes
        if coordinator.pages != pages || coordinator.mode != mode || coordinator.feed != feed || refreshing {
            coordinator.feed = feed
            coordinator.refreshes = refreshes
            coordinator.pages = pages
            coordinator.mode = mode
            coordinator.applyPosts(animated: true, refreshing: refreshing)
        }
        context.coordinator.node?.setTabBar(height: tabBarHeight, isMinimized: isTabBarMinimized)
    }
}
