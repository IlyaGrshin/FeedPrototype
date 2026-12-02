import SwiftUI
import NewsFeed

/// Telegram's News tab (`NewsFeedView`) under Telegram's own tab bar (`NewsTabBar`). Chats and Settings are
/// only placeholders here: the prototype is the feed.
struct FeedScreen: View {
    enum TabItem: Hashable { case chats, feed, settings }

    @State private var tab: TabItem = .feed
    @State private var feed: MockNewsFeed.Feed = .forYou
    /// Bumped when the feed is refreshed (the mix applied as the wave reaches it, a reload): it plays its
    /// refresh, old posts out and new ones in from the top.
    @State private var feedRefreshes = 0
    /// The feed's topic mix, saved from the tuning panel (the bar's leading button).
    @State private var feedMix: NewsFeedMix = .standard
    /// The tuning panel spans the screen's width less the menu's margins.
    @State private var screenWidth: CGFloat = 402
    /// The News search is open: the bar steps aside for the field, the tab bar too.
    @State private var isFeedSearchActive = false
    /// The tab bar is minimized to the selected tab: scrolling the feed down minimizes it, up expands it.
    @State private var isTabBarMinimized = false
    /// `-newsFeedMode expanded` opens the feed expanded.
    @State private var feedMode: NewsFeedMode = UserDefaults.standard.string(forKey: "newsFeedMode") == "expanded" ? .expanded : .compact

    var body: some View {
        tabs
        .tint(Self.accent)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if tab == .feed {
                feedToolbar
            }
        }
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar(tab == .feed && isFeedSearchActive ? .hidden : .visible, for: .navigationBar)
        .preferredColorScheme(.light)
    }

    /// News, Chats and Settings under `NewsTabBar` instead of a `TabView`'s bar, which can't be told
    /// when to minimize. The tabs stay mounted (hidden ones transparent), so the feed keeps its place.
    private var tabs: some View {
        ZStack {
            NewsFeedView(
                feed: $feed, mix: feedMix, mode: feedMode, refreshes: feedRefreshes, isSearchActive: $isFeedSearchActive,
                tabBarHeight: NewsTabBar<TabItem>.height, isTabBarMinimized: tab == .feed && isTabBarMinimized
            ) { isUp in
                withAnimation(.spring(duration: 0.45, bounce: 0.15)) { isTabBarMinimized = !isUp }
            }
            .opacity(tab == .feed ? 1 : 0)
            .allowsHitTesting(tab == .feed)
            // `-newsFeedSwitch YES` flips "For you" / "Added" every 1.5 s, for recordings of the switch.
            .task {
                guard UserDefaults.standard.bool(forKey: "newsFeedSwitch") else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1.5))
                    feed = feed == .forYou ? .added : .forYou
                }
            }
            // `-newsFeedRefresh YES` reloads the feed every 3 s.
            .task {
                guard UserDefaults.standard.bool(forKey: "newsFeedRefresh") else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(3))
                    feedRefreshes += 1
                }
            }
            placeholder("Chats")
                .opacity(tab == .chats ? 1 : 0)
                .allowsHitTesting(tab == .chats)
            placeholder("Settings")
                .opacity(tab == .settings ? 1 : 0)
                .allowsHitTesting(tab == .settings)
        }
        .overlay(alignment: .bottom) {
            if !(tab == .feed && isFeedSearchActive) {
                NewsTabBar(
                    tabs: [
                        .init(item: TabItem.feed, title: "News", image: Self.newsTabIcon),
                        .init(item: .chats, title: "Chats", image: UIImage(named: "ChatListTabChats") ?? UIImage(), badge: 3),
                        .init(item: .settings, title: "Settings", image: Self.settingsAvatar, isTemplate: false),
                    ],
                    selection: $tab,
                    isMinimized: tab == .feed && isTabBarMinimized
                ) {
                    withAnimation(.spring(duration: 0.45, bounce: 0.15)) { isTabBarMinimized = false }
                }
                .padding(.bottom, NewsTabBar<TabItem>.bottomInset)
                .ignoresSafeArea(.container, edges: .bottom)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .ignoresSafeArea(.keyboard)
        .animation(.spring(duration: 0.4), value: isFeedSearchActive)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { screenWidth = $0 }
    }

    /// The bar: the feed's tuning panel on the left, "For you" / "Added" in the middle, the Compact / Expanded
    /// toggle on the right.
    @ToolbarContentBuilder
    private var feedToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            NewsFeedTuneButton(mix: feedMix, panelWidth: screenWidth - NewsFeedTuneButton.screenInset * 2) {
                feedMix = $0
                feedRefreshes += 1
            }
        }
        ToolbarItem(placement: .principal) {
            Picker("Feed", selection: $feed) {
                ForEach(MockNewsFeed.Feed.allCases, id: \.self) { feed in
                    Text(feed.title).tag(feed)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 227)
        }
        ToolbarItem(placement: .topBarTrailing) {
            NewsFeedModeButton(mode: feedMode, onSelectMode: { feedMode = $0 })
        }
    }

    /// Telegram's accent, #0088FF.
    private static let accent = Color(red: 0, green: 0x88 / 255, blue: 1)

    private static let newsTabIcon: UIImage = UIImage(systemName: "newspaper.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .medium)) ?? UIImage()

    /// The Settings tab's icon: the user's photo in a circle, as in Telegram.
    private static let settingsAvatar: UIImage = {
        let size = CGSize(width: 28, height: 28)
        let photo = UIImage(named: "ChatListAvatarJames")
        return UIGraphicsImageRenderer(size: size).image { _ in
            UIBezierPath(ovalIn: CGRect(origin: .zero, size: size)).addClip()
            photo?.draw(in: CGRect(origin: .zero, size: size))
        }.withRenderingMode(.alwaysOriginal)
    }()

    private func placeholder(_ name: String) -> some View {
        ContentUnavailableView(name, systemImage: "hammer", description: Text("Not part of this prototype"))
    }
}
