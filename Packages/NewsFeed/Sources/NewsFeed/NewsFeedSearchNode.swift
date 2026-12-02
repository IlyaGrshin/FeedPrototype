import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit

/// A cashtag search's results (the modal a tapped "$GRAM" opens): the asset's card first, then the posts
/// that mention it, in the feed's format. The app lays its search field over the top (`topInset`), and the
/// list scrolls under it behind the feed's edge effect.
public final class NewsFeedSearchNode: ASDisplayNode {
    public let listView: ListViewImpl

    public var openPost: (NewsFeedPost) -> Void = { _ in }
    public var openCashtag: (String) -> Void = { _ in }

    private let topEdgeEffectView = NewsFeedEdgeEffectView()

    private var market: NewsFeedMarket?
    private var posts: [NewsFeedPost] = []
    private var mode: NewsFeedMode = .compact
    private var expandedTextIds = Set<String>()
    /// What the list shows now: the card (or not), the posts and their mode.
    private var shownMarket: NewsFeedMarket?
    private var shownPosts: [NewsFeedPost] = []
    private var shownMode: NewsFeedMode = .compact
    private var didLayout = false

    private var size = CGSize()
    private var topInset: CGFloat = 0.0

    private lazy var interaction: NewsFeedInteraction = NewsFeedInteraction(
        toggleText: { [weak self] id in
            self?.toggleText(id: id)
        },
        openPost: { [weak self] post in
            self?.openPost(post)
        },
        openCashtag: { [weak self] cashtag in
            self?.openCashtag(cashtag)
        }
    )

    override public init() {
        self.listView = ListViewImpl()
        super.init()
        self.backgroundColor = .white
        self.addSubnode(self.listView)
        self.listView.visibleContentOffsetChanged = { [weak self] offset, transition in
            self?.updateStickyAvatars(transition: transition)
            self?.updateTopEdgeEffect(offset: offset, transition: transition)
        }
    }

    override public func didLoad() {
        super.didLoad()
        self.view.addSubview(self.topEdgeEffectView)
        self.topEdgeEffectView.alpha = 0.0
        self.listView.scroller.keyboardDismissMode = .onDrag
    }

    /// The node's size, the search field's band at the top and what covers the bottom (the home indicator,
    /// the keyboard).
    public func updateLayout(size: CGSize, topInset: CGFloat, bottomInset: CGFloat, transition: ContainedViewLayoutTransition) {
        self.size = size
        self.topInset = topInset
        transition.updateFrame(node: self.listView, frame: CGRect(origin: .zero, size: size))

        let edgeFrame = CGRect(x: 0.0, y: 0.0, width: size.width, height: topInset + 14.0)
        transition.updateFrame(view: self.topEdgeEffectView, frame: edgeFrame)
        self.topEdgeEffectView.update(content: .white, blur: true, alpha: 0.85, size: edgeFrame.size, edge: .top, edgeSize: min(54.0, edgeFrame.height), transition: transition)

        let (duration, curve) = listAnimation(transition)
        self.listView.transaction(
            deleteIndices: [],
            insertIndicesAndItems: [],
            updateIndicesAndItems: [],
            options: [.Synchronous, .LowLatency],
            scrollToItem: nil,
            updateSizeAndInsets: ListViewUpdateSizeAndInsets(size: size, insets: UIEdgeInsets(top: topInset, left: 0.0, bottom: bottomInset, right: 0.0), duration: duration, curve: curve),
            stationaryItemRange: nil,
            updateOpaqueState: nil,
            completion: { [weak self] _ in
                self?.updateStickyAvatars(transition: .immediate)
            }
        )
        if !self.didLayout {
            self.didLayout = true
            self.setItems(animated: false)
        }
    }

    /// Shows the card for `market` (nil: none) and `posts` in `mode`. A new set of results fades in.
    public func update(market: NewsFeedMarket?, posts: [NewsFeedPost], mode: NewsFeedMode, animated: Bool) {
        self.market = market
        self.posts = posts
        self.mode = mode
        if self.didLayout {
            self.setItems(animated: animated)
        }
    }

    public func scrollToTop() {
        self.listView.transaction(
            deleteIndices: [],
            insertIndicesAndItems: [],
            updateIndicesAndItems: [],
            options: [.Synchronous, .LowLatency],
            scrollToItem: ListViewScrollToItem(index: 0, position: .top(0.0), animated: true, curve: .Default(duration: nil), directionHint: .Up),
            updateSizeAndInsets: nil,
            stationaryItemRange: nil,
            updateOpaqueState: nil
        )
    }

    private var postOffset: Int {
        return self.market == nil ? 0 : 1
    }

    private func postItem(at index: Int) -> NewsFeedItem {
        let post = self.posts[index]
        return NewsFeedItem(post: post, mode: self.mode, isTextExpanded: self.expandedTextIds.contains(post.id), hasTopSeparator: index != 0 || self.market != nil, interaction: self.interaction)
    }

    /// Telegram's search update (`mergeListsStableWithUpdates` + an asynchronous transaction): rows kept in the
    /// same order stay — the card above all, with its hosted price view and its chart — and are updated only
    /// if they changed; the rest is removed and inserted, laid out off the main thread, fading in when ready.
    /// Removing and re-inserting every row (the card included) synchronously on every keystroke lagged.
    private func setItems(animated: Bool) {
        let marketKey = "\u{0}market"
        let previousKeys = (self.shownMarket != nil ? [marketKey] : []) + self.shownPosts.map(\.id)
        let keys = (self.market != nil ? [marketKey] : []) + self.posts.map(\.id)
        let previousPostById = Dictionary(self.shownPosts.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let previousIndexByKey = Dictionary(previousKeys.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })

        let kept = Set(previousKeys).intersection(keys).filter { $0 != marketKey || self.shownMarket === self.market }
        let canKeep = previousKeys.filter { kept.contains($0) } == keys.filter { kept.contains($0) }
        let modeChanged = self.shownMode != self.mode

        var deletes: [ListViewDeleteItem] = []
        var inserts: [ListViewInsertItem] = []
        var updates: [ListViewUpdateItem] = []
        for (index, key) in previousKeys.enumerated().reversed() where !canKeep || !kept.contains(key) {
            deletes.append(ListViewDeleteItem(index: index, directionHint: nil))
        }
        for (index, key) in keys.enumerated() {
            let item: ListViewItem
            var changed = true
            if key == marketKey, let market = self.market {
                item = NewsFeedAssetItem(market: market)
                changed = false
            } else {
                let postIndex = index - self.postOffset
                item = self.postItem(at: postIndex)
                if let previousIndex = previousIndexByKey[key], let previous = previousPostById[key] {
                    let previousPostIndex = previousIndex - (self.shownMarket != nil ? 1 : 0)
                    let hadSeparator = previousPostIndex != 0 || self.shownMarket != nil
                    let hasSeparator = postIndex != 0 || self.market != nil
                    changed = modeChanged || previous != self.posts[postIndex] || hadSeparator != hasSeparator
                }
            }
            if canKeep, kept.contains(key), let previousIndex = previousIndexByKey[key] {
                if changed {
                    updates.append(ListViewUpdateItem(index: index, previousIndex: previousIndex, item: item, directionHint: nil))
                }
            } else {
                inserts.append(ListViewInsertItem(index: index, previousIndex: nil, item: item, directionHint: nil))
            }
        }
        self.shownMarket = self.market
        self.shownPosts = self.posts
        self.shownMode = self.mode

        var options: ListViewDeleteAndInsertOptions = []
        if !animated || modeChanged {
            options.formUnion([.Synchronous, .LowLatency])
        }
        if animated {
            options.insert(modeChanged ? .AnimateInsertion : .AnimateAlpha)
        }
        self.listView.transaction(
            deleteIndices: deletes,
            insertIndicesAndItems: inserts,
            updateIndicesAndItems: updates,
            options: options,
            scrollToItem: nil,
            updateSizeAndInsets: nil,
            stationaryItemRange: nil,
            updateOpaqueState: nil,
            completion: { [weak self] _ in
                self?.updateStickyAvatars(transition: .immediate)
            }
        )
    }

    private func toggleText(id: String) {
        if self.expandedTextIds.contains(id) {
            self.expandedTextIds.remove(id)
        } else {
            self.expandedTextIds.insert(id)
        }
        guard let index = self.posts.firstIndex(where: { $0.id == id }) else {
            return
        }
        let listIndex = index + self.postOffset
        self.listView.transaction(
            deleteIndices: [],
            insertIndicesAndItems: [],
            updateIndicesAndItems: [ListViewUpdateItem(index: listIndex, previousIndex: listIndex, item: self.postItem(at: index), directionHint: nil)],
            options: [.AnimateInsertion, .Synchronous, .LowLatency],
            scrollToItem: nil,
            updateSizeAndInsets: nil,
            stationaryItemRange: (listIndex, Int.max),
            updateOpaqueState: nil,
            completion: { [weak self] _ in
                self?.updateStickyAvatars(transition: .immediate)
            }
        )
    }

    /// Expanded posts' avatars stick under the search field, as in the feed.
    private func updateStickyAvatars(transition: ContainedViewLayoutTransition) {
        let top = self.topInset
        self.listView.forEachItemNode { node in
            if let node = node as? NewsFeedItemNode {
                node.updateVisibleTop(top - node.frame.minY, transition: transition)
            }
        }
    }

    /// At rest the card lies right under the field: the effect comes in over the first 14pt of scrolling.
    private func updateTopEdgeEffect(offset: ListViewVisibleContentOffset, transition: ContainedViewLayoutTransition) {
        let alpha: CGFloat
        switch offset {
        case let .known(value):
            alpha = max(0.0, min(1.0, value / 14.0))
        case .unknown:
            alpha = 1.0
        case .none:
            alpha = 0.0
        }
        if self.topEdgeEffectView.alpha != alpha {
            transition.updateAlpha(layer: self.topEdgeEffectView.layer, alpha: alpha)
        }
    }

    /// Debug: scrubs the card's chart at `fraction` of its width.
    public func debugScrub(at fraction: CGFloat?) {
        self.market?.debugScrub(at: fraction)
    }
}

private func listAnimation(_ transition: ContainedViewLayoutTransition) -> (Double, ListViewAnimationCurve) {
    switch transition {
    case .immediate:
        return (0.0, .Default(duration: nil))
    case let .animated(duration, _):
        return (duration, .Spring(duration: duration))
    }
}
