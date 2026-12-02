import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit

/// One feed of the pager ("For you", "Added"): its own list, posts and opened texts, so each keeps its place
/// while the other is shown.
private final class NewsFeedPage {
    let listView: ListViewImpl
    var posts: [NewsFeedPost] = []
    var expandedTextIds = Set<String>()
    var didSetupItems = false
    var didInsertHeader = false
    var interaction: NewsFeedInteraction?

    init() {
        self.listView = ListViewImpl()
        self.listView.accessibilityPageScrolledString = { row, count in
            return "\(row) of \(count)"
        }
    }
}

/// The News tab's feed: a Display `ListView` per feed ("For you", "Added") with a `NewsFeedItem` per post,
/// under a search field supplied by the app. It fills its host and scrolls under the navigation and tab
/// bars; their heights reach it as its view's safe area.
///
/// The feeds are pages side by side, as Telegram's chat list folders (`ChatListContainerNode`): a horizontal
/// swipe drags them across the screen at the finger and lets go to either page; picking a segment slides
/// them the same way. The search field and the edge effects aren't paged: they stay on the screen over
/// whichever page is there.
///
/// The search field isn't a row but a view over the list that follows the list's first row (an empty
/// spacer), as Telegram's search bar follows its list: so when the search is activated it can leave the
/// list and move up into the navigation bar's place (the app hides the bar), staying there over the
/// results, and come back down into its row when the search closes.
public final class NewsFeedNode: ASDisplayNode, ASGestureRecognizerDelegate {
    private let pages: [NewsFeedPage]
    private var selectedIndex = 0
    private var selectedPage: NewsFeedPage {
        return self.pages[self.selectedIndex]
    }
    /// A swipe moved to another page (its index); the app picks its segment.
    public var selectedPageChanged: (Int) -> Void = { _ in }

    public var openPost: (NewsFeedPost) -> Void = { _ in }
    /// A cashtag ("$GRAM") was tapped in a post.
    public var openCashtag: (String) -> Void = { _ in }
    /// Added to the safe area's top: the system bar hosting the feed is 6pt taller than Telegram's own, which
    /// put the search field at 120pt instead of 114pt.
    public var topInsetAdjustment: CGFloat = 0.0

    private let searchView: UIView
    private let searchHeight: CGFloat
    private let searchTopInset: CGFloat
    private var isSearchActive = false
    /// The search field's frame and the list's insets are animated by a search transition until then; scroll
    /// updates meanwhile mustn't set them directly.
    private var searchTransitionEnd: Double = 0.0

    private var mode: NewsFeedMode = .compact

    private struct Layout: Equatable {
        var size: CGSize
        var safeInsets: UIEdgeInsets
        var isSearchActive: Bool
    }
    private var validLayout: Layout?
    /// The list's insets for the current layout.
    private var listInsets = UIEdgeInsets()
    /// Where the pinned search field sits (just under the status bar) and where the visible area starts.
    private var pinnedSearchFrame = CGRect()
    private var visibleTop: CGFloat = 0.0
    /// The safe area's top while the navigation bar is shown: closing the search, the bar comes back only
    /// after the feed has started moving down to it.
    private var barSafeTop: CGFloat?

    /// The pages' offset from rest, in screen widths, while a swipe drags them (Telegram's `transitionFraction`):
    /// positive brings the previous page in from the left.
    private var transitionFraction: CGFloat = 0.0
    /// Where a caught page slide was when the swipe took it over.
    private var transitionFractionOffset: CGFloat = 0.0
    private var panRecognizer: InteractiveTransitionGestureRecognizer?

    /// `searchView` sits `searchTopInset` below the bar and is `searchHeight` tall; `pageCount` feeds are paged.
    public init(pageCount: Int = 1, searchView: UIView, searchHeight: CGFloat, searchTopInset: CGFloat) {
        self.searchView = searchView
        self.searchHeight = searchHeight
        self.searchTopInset = searchTopInset
        self.pages = (0 ..< max(1, pageCount)).map { _ in NewsFeedPage() }

        super.init()

        self.setViewBlock({
            return NewsFeedBackingView()
        })
        self.backgroundColor = .white
        self.clipsToBounds = true

        for page in self.pages {
            page.interaction = NewsFeedInteraction(
                toggleText: { [weak self, weak page] id in
                    guard let self, let page else {
                        return
                    }
                    self.toggleText(id: id, page: page)
                },
                openPost: { [weak self] post in
                    self?.openPost(post)
                },
                openCashtag: { [weak self] cashtag in
                    self?.openCashtag(cashtag)
                }
            )
            self.addSubnode(page.listView)
            page.listView.visibleContentOffsetChanged = { [weak self, weak page] offset, transition in
                guard let self, let page else {
                    return
                }
                self.updateStickyAvatars(page: page, transition: transition)
                self.updateTopEdgeEffect(transition: transition)
                self.updateSearchPosition(transition: transition)
                if page === self.selectedPage {
                    self.updateScrollDirection(offset: offset)
                    self.updateShowLess(animated: false)
                }
            }
        }
    }

    override public func didLoad() {
        super.didLoad()
        (self.view as? NewsFeedBackingView)?.target = self
        self.view.addSubview(self.searchView)
        self.view.addSubview(self.topEdgeEffectView)
        self.view.addSubview(self.bottomEdgeEffectView)
        self.view.addSubview(self.showLessButton)
        self.showLessButton.addTarget(self, action: #selector(self.showLessPressed), for: .touchUpInside)

        // Telegram's folder pager recognizer: it decides on the first points of movement, so the lists'
        // vertical scroll, which waits for it, isn't held up. The 16pt at the left edge stay the swipe-back's.
        let panRecognizer = InteractiveTransitionGestureRecognizer(target: self, action: #selector(self.panGesture(_:)), allowedDirections: { [weak self] point in
            guard let self else {
                return []
            }
            return self.allowedPagingDirections(at: point)
        }, edgeWidth: .constant(16.0))
        panRecognizer.delegate = self.wrappedGestureRecognizerDelegate
        panRecognizer.delaysTouchesBegan = false
        panRecognizer.cancelsTouchesInView = true
        self.panRecognizer = panRecognizer
        self.view.addGestureRecognizer(panRecognizer)
    }

    // MARK: Show less

    /// Twitter's floating "Show less": while a post opened with "Show more" runs past the bottom of the
    /// screen, a glass capsule over the tab bar collapses it without scrolling back up to its start.
    private let showLessButton = NewsFeedShowLessButton()
    private var showLessPostId: String?
    /// From the screen's bottom edge to the tab bar's center line (`NewsTabBar.centerFromBottom`).
    public var tabBarCenterFromBottom: CGFloat = 52.0

    private func updateShowLess(animated: Bool) {
        guard let layout = self.validLayout else {
            return
        }
        let visibleBottom = layout.size.height - self.listInsets.bottom
        var target: String?
        // It belongs to a post of the page on screen: not while the pages are dragged.
        let isPaging = self.transitionFraction != 0.0
        self.selectedPage.listView.forEachVisibleItemNode { node in
            guard target == nil, let node = node as? NewsFeedItemNode, let (id, textFrame) = node.expandedTextTarget else {
                return
            }
            let frame = textFrame.offsetBy(dx: 0.0, dy: node.frame.minY)
            // Its text started on screen and goes on below the bottom.
            if frame.minY < visibleBottom - 80.0 && frame.maxY > visibleBottom {
                target = id
            }
        }
        if isPaging {
            target = nil
        }
        self.showLessPostId = target ?? self.showLessPostId
        let isShown = target != nil

        // 12pt over the tab bar; with the bar minimized, in its row (the circle's center line), centered.
        let size = self.showLessButton.sizeThatFits(layout.size)
        let centerY: CGFloat
        if self.tabBarHeight > 0.0 && self.isTabBarMinimized {
            centerY = layout.size.height - self.tabBarCenterFromBottom
        } else {
            centerY = layout.size.height - self.listInsets.bottom - 12.0 - size.height / 2.0
        }
        let center = CGPoint(x: layout.size.width / 2.0, y: floorToScreenPixels(centerY))
        self.showLessButton.bounds = CGRect(origin: .zero, size: size)
        if animated && self.showLessButton.isShown {
            UIView.animate(withDuration: 0.45, delay: 0.0, usingSpringWithDamping: 0.82, initialSpringVelocity: 0.0, options: [.beginFromCurrentState, .allowUserInteraction], animations: {
                self.showLessButton.center = center
            })
        } else if self.showLessButton.layer.animation(forKey: "position") == nil {
            self.showLessButton.center = center
        }
        self.showLessButton.setShown(isShown)
    }

    @objc private func showLessPressed() {
        guard let id = self.showLessPostId else {
            return
        }
        self.toggleText(id: id, page: self.selectedPage)
    }

    // MARK: Search

    /// The search field was activated (or closed): it moves up into the navigation bar's place (or back down
    /// into the list), the list's insets follow, over Telegram's search transition spring.
    public func setSearchActive(_ isActive: Bool) {
        guard self.isSearchActive != isActive else {
            return
        }
        self.isSearchActive = isActive
        let duration = 0.4
        self.searchTransitionEnd = CACurrentMediaTime() + duration
        // Active, the field leaves the list for the top of the screen, above the edge effect; at rest it's
        // part of the content scrolling under it.
        if isActive {
            self.view.bringSubviewToFront(self.searchView)
        } else {
            self.view.insertSubview(self.searchView, belowSubview: self.topEdgeEffectView)
        }
        self.updateLayout(transition: .animated(duration: duration, curve: .spring))
    }

    private var searchSpacerHeight: CGFloat {
        return self.searchTopInset + self.searchHeight
    }

    /// At rest the field rides on the list's first row; active it's pinned under the status bar. It isn't
    /// paged: while a swipe drags the pages it stays across the screen and goes from its row on one page
    /// toward its row on the other (the same place, unless one of them has scrolled it away).
    private func updateSearchPosition(transition: ContainedViewLayoutTransition) {
        guard let layout = self.validLayout else {
            return
        }
        if !transition.isAnimated && CACurrentMediaTime() < self.searchTransitionEnd {
            return
        }
        let y: CGFloat
        if self.isSearchActive {
            y = self.pinnedSearchFrame.minY
        } else {
            let fieldY: (NewsFeedPage) -> CGFloat = { page in
                var headerNode: ASDisplayNode?
                page.listView.forEachItemNode { node in
                    if node is NewsFeedHeaderItemNode {
                        headerNode = node
                    }
                }
                // Scrolled far away, the row isn't loaded.
                return headerNode.flatMap { $0.frame.minY + self.searchTopInset } ?? -self.searchHeight * 2.0
            }
            let currentY = fieldY(self.selectedPage)
            if let (neighbor, fraction) = self.neighborPage() {
                y = currentY + (fieldY(neighbor) - currentY) * fraction
            } else {
                y = currentY
            }
        }
        transition.updateFrame(view: self.searchView, frame: CGRect(x: 0.0, y: y, width: layout.size.width, height: self.searchHeight))
    }

    // MARK: Pages

    /// The page a swipe is bringing in, and how far in it is (0…1).
    private func neighborPage() -> (NewsFeedPage, CGFloat)? {
        guard self.transitionFraction != 0.0 else {
            return nil
        }
        let index = self.selectedIndex + (self.transitionFraction > 0.0 ? -1 : 1)
        guard self.pages.indices.contains(index) else {
            return nil
        }
        return (self.pages[index], min(1.0, abs(self.transitionFraction)))
    }

    /// Each page a screen's width from the next, the selected one at the swipe's offset (Telegram's
    /// `ChatListContainerNode` layout: `(index − selected + transitionFraction) × width`).
    private func updatePageFrames(transition: ContainedViewLayoutTransition) {
        guard let layout = self.validLayout else {
            return
        }
        for (index, page) in self.pages.enumerated() {
            let x = (CGFloat(index - self.selectedIndex) + self.transitionFraction) * layout.size.width
            transition.updateFrame(node: page.listView, frame: CGRect(origin: CGPoint(x: x, y: 0.0), size: layout.size))
        }
        self.updateSearchPosition(transition: transition)
        self.updateTopEdgeEffect(transition: transition)
    }

    /// Shows page `index`: picked from the bar, the pages slide over on Telegram's folder spring.
    private func selectPage(_ index: Int, animated: Bool) {
        guard index != self.selectedIndex, self.pages.indices.contains(index) else {
            return
        }
        self.alignScrollOffsets(to: self.selectedPage)
        self.selectedIndex = index
        self.transitionFraction = 0.0
        self.transitionFractionOffset = 0.0
        self.updatePageFrames(transition: animated ? .animated(duration: 0.45, curve: .spring) : .immediate)
        self.selectedPageDidChange()
    }

    /// The other pages scroll so the search field sits where it sits on `page` (Telegram scrolls its other
    /// folders to the header's offset as a swipe begins). Only near the top: a page scrolled deep, with the
    /// field away on both, keeps its place.
    private func alignScrollOffsets(to page: NewsFeedPage) {
        let range = self.searchSpacerHeight
        let target: CGFloat
        if case let .known(value) = page.listView.visibleContentOffset() {
            target = max(0.0, min(value, range))
        } else {
            target = range
        }
        for other in self.pages where other !== page {
            guard case let .known(value) = other.listView.visibleContentOffset(), min(value, range) != target else {
                continue
            }
            other.listView.stopScrolling()
            let scroller = other.listView.scroller
            scroller.contentOffset = CGPoint(x: 0.0, y: scroller.contentOffset.y + target - value)
        }
    }

    private func selectedPageDidChange() {
        self.registerContentScrollView()
        // The tab bar follows the new page's scroll from here; near its top it expands.
        self.lastContentOffset = nil
        self.directionTravel = 0.0
        if case let .known(value) = self.selectedPage.listView.visibleContentOffset(), value < 30.0, self.isScrollingUp != true {
            self.isScrollingUp = true
            self.scrollDirectionChanged(true)
        }
        self.updateShowLess(animated: true)
    }

    /// Both ways in the middle of the screen (the 16pt at the left edge are the swipe-back's), never during a
    /// search or over an album, which scrolls sideways itself.
    private func allowedPagingDirections(at point: CGPoint) -> InteractiveTransitionGestureRecognizerDirections {
        guard self.pages.count > 1, !self.isSearchActive else {
            return []
        }
        var view = self.view.hitTest(point, with: nil)
        while let current = view, current !== self.view {
            if let scrollView = current as? UIScrollView, scrollView.contentSize.width > scrollView.bounds.width + 0.5 {
                return []
            }
            view = current.superview
        }
        return [.leftCenter, .rightCenter]
    }

    @objc private func panGesture(_ recognizer: InteractiveTransitionGestureRecognizer) {
        guard let layout = self.validLayout else {
            return
        }
        switch recognizer.state {
        case .began:
            self.transitionFractionOffset = 0.0
            self.alignScrollOffsets(to: self.selectedPage)
            // A slide still running is caught where it is.
            if let presentation = self.selectedPage.listView.layer.presentation(), presentation.frame.minX != 0.0 {
                for page in self.pages {
                    page.listView.layer.removeAllAnimations()
                }
                self.searchView.layer.removeAllAnimations()
                self.transitionFraction = presentation.frame.minX / layout.size.width
                self.transitionFractionOffset = self.transitionFraction
                self.updatePageFrames(transition: .immediate)
            }
            self.updateShowLess(animated: false)
        case .changed:
            let translation = recognizer.translation(in: self.view)
            var transitionFraction = translation.x / layout.size.width
            // Past the first and the last page the pages rubber-band (Telegram's `rubberBandingOffset`).
            func rubberBandingOffset(offset: CGFloat) -> CGFloat {
                let range: CGFloat = 600.0
                let coefficient: CGFloat = 0.4
                return (1.0 - (1.0 / ((offset * coefficient / range) + 1.0))) * range
            }
            if self.selectedIndex <= 0 && translation.x > 0.0 {
                transitionFraction = rubberBandingOffset(offset: translation.x) / layout.size.width
            }
            if self.selectedIndex >= self.pages.count - 1 && translation.x < 0.0 {
                transitionFraction = -rubberBandingOffset(offset: -translation.x) / layout.size.width
            }
            self.transitionFraction = transitionFraction + self.transitionFractionOffset
            self.updatePageFrames(transition: .immediate)
        case .ended, .cancelled:
            // Telegram's rule: a flick goes the way it's thrown (back if it's thrown back), a slow release past
            // half the screen goes on.
            let translation = recognizer.translation(in: self.view)
            let velocity = recognizer.velocity(in: self.view)
            var toNext: Bool?
            if recognizer.state == .cancelled {
                toNext = nil
            } else if abs(velocity.x) > 10.0 {
                if translation.x < 0.0 {
                    toNext = velocity.x >= 0.0 ? nil : true
                } else {
                    toNext = velocity.x <= 0.0 ? nil : false
                }
            } else if abs(translation.x) > layout.size.width / 2.0 {
                toNext = translation.x < 0.0
            }
            var index = self.selectedIndex
            if let toNext {
                index = max(0, min(self.pages.count - 1, index + (toNext ? 1 : -1)))
            }
            let changed = index != self.selectedIndex
            self.selectedIndex = index
            self.transitionFraction = 0.0
            self.transitionFractionOffset = 0.0
            self.updatePageFrames(transition: .animated(duration: 0.45, curve: .spring))
            if changed {
                self.selectedPageDidChange()
                self.selectedPageChanged(index)
            } else {
                self.updateShowLess(animated: false)
            }
        default:
            break
        }
    }

    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        return false
    }

    /// The pans inside the feed (the lists', the albums') wait for the pager to fail, as in Telegram; the
    /// swipe-back on the navigation's container doesn't (it waits for the pans under it: both waiting would
    /// lock them up).
    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === self.panRecognizer, otherGestureRecognizer is UIPanGestureRecognizer, !(otherGestureRecognizer is InteractiveTransitionGestureRecognizer) else {
            return false
        }
        if let view = otherGestureRecognizer.view, view.isDescendant(of: self.view) {
            return true
        }
        return false
    }

    // MARK: Tab bar

    /// Reports the scroll direction as it settles: `false` after 8pt down (the screen minimizes its tab bar),
    /// `true` after 4pt up or near the top (it expands it again, at once).
    public var scrollDirectionChanged: (_ isScrollingUp: Bool) -> Void = { _ in }

    private var lastContentOffset: CGFloat?
    private var isScrollingUp: Bool?
    /// Travel in the current direction since it last changed.
    private var directionTravel: CGFloat = 0.0

    private func updateScrollDirection(offset: ListViewVisibleContentOffset) {
        guard case let .known(value) = offset else {
            self.lastContentOffset = nil
            return
        }
        defer {
            self.lastContentOffset = value
        }
        guard let lastContentOffset = self.lastContentOffset else {
            return
        }
        let delta = value - lastContentOffset
        if delta == 0.0 {
            return
        }
        if (delta > 0.0) != (self.directionTravel > 0.0) {
            self.directionTravel = 0.0
        }
        self.directionTravel += delta
        let isScrollingUp: Bool
        if value < 30.0 {
            isScrollingUp = true
        } else if self.directionTravel > 8.0 {
            isScrollingUp = false
        } else if self.directionTravel < -4.0 {
            isScrollingUp = true
        } else {
            return
        }
        if isScrollingUp != self.isScrollingUp {
            self.isScrollingUp = isScrollingUp
            self.scrollDirectionChanged(isScrollingUp)
        }
    }

    /// The screen's tab bar (`NewsTabBar`, the system one can't be told when to minimize): the space it takes
    /// at the bottom (the list's bottom inset; 0 for none) and whether it's minimized to the selected tab's
    /// circle. Minimized, the bottom edge effect shrinks to the home indicator's zone and "Show less" moves
    /// down into the bar's row; expanding, the bar pushes it back up.
    public func setTabBar(height: CGFloat, isMinimized: Bool) {
        let heightChanged = height != self.tabBarHeight
        let minimizedChanged = isMinimized != self.isTabBarMinimized
        guard heightChanged || minimizedChanged else {
            return
        }
        self.tabBarHeight = height
        self.isTabBarMinimized = isMinimized
        if heightChanged {
            self.validLayout = nil
            self.updateLayout(transition: .immediate)
        } else if let layout = self.validLayout {
            self.updateBottomEdgeEffect(size: layout.size, safeBottom: layout.safeInsets.bottom, transition: .animated(duration: 0.45, curve: .spring))
            self.updateShowLess(animated: true)
        }
    }

    private var tabBarHeight: CGFloat = 0.0
    private var isTabBarMinimized = false

    // MARK: Edge effects

    /// Under the navigation bar and over the tab bar: the list's white fading toward the screen's edge over a
    /// progressive blur, as Telegram's chat list draws them (`ChatListNavigationBar`: blur, tint 0.85, a 54pt
    /// edge, 14pt below the bar; `ChatListContainerItemNode`: tint 0.6, a 40pt edge, 8pt above the tab bar —
    /// with the blur here too).
    private let topEdgeEffectView = NewsFeedEdgeEffectView()
    private let bottomEdgeEffectView = NewsFeedEdgeEffectView()

    private func updateEdgeEffects(size: CGSize, topInset: CGFloat, bottomInset: CGFloat, transition: ContainedViewLayoutTransition) {
        let topHeight = topInset + 14.0
        let topFrame = CGRect(x: 0.0, y: 0.0, width: size.width, height: topHeight)
        transition.updateFrame(view: self.topEdgeEffectView, frame: topFrame)
        self.topEdgeEffectView.update(content: .white, blur: true, alpha: 0.85, size: topFrame.size, edge: .top, edgeSize: min(54.0, topHeight), transition: transition)

        self.updateBottomEdgeEffect(size: size, safeBottom: bottomInset, transition: transition)
    }

    /// The tab bar's height + 8pt; minimized, the home indicator's + 24pt.
    private func updateBottomEdgeEffect(size: CGSize, safeBottom: CGFloat, transition: ContainedViewLayoutTransition) {
        let barHeight = max(safeBottom, self.tabBarHeight)
        let bottomHeight = self.isTabBarMinimized ? min(barHeight + 8.0, safeBottom + 24.0) : barHeight + 8.0
        let bottomFrame = CGRect(x: 0.0, y: size.height - bottomHeight, width: size.width, height: bottomHeight)
        transition.updateFrame(view: self.bottomEdgeEffectView, frame: bottomFrame)
        self.bottomEdgeEffectView.update(content: .white, blur: true, alpha: 0.6, size: bottomFrame.size, edge: .bottom, edgeSize: min(40.0, bottomHeight), transition: transition)
        self.bottomEdgeEffectView.alpha = bottomHeight > 21.0 ? 1.0 : 0.0
    }

    /// The search field lies right under the bar at rest: the top effect would wash out its upper edge, so it
    /// comes in over the first 14pt of scrolling, as the system's scroll edge effect does. While the pages
    /// are dragged it goes from the one page's to the other's.
    private func updateTopEdgeEffect(transition: ContainedViewLayoutTransition) {
        let pageAlpha: (NewsFeedPage) -> CGFloat = { page in
            switch page.listView.visibleContentOffset() {
            case let .known(value):
                return max(0.0, min(1.0, value / 14.0))
            case .unknown:
                return 1.0
            case .none:
                return 0.0
            }
        }
        var alpha = pageAlpha(self.selectedPage)
        if let (neighbor, fraction) = self.neighborPage() {
            alpha += (pageAlpha(neighbor) - alpha) * fraction
        }
        if self.topEdgeEffectView.alpha != alpha {
            transition.updateAlpha(layer: self.topEdgeEffectView.layer, alpha: alpha)
        }
    }

    // MARK: Layout

    fileprivate func backingViewLayout() {
        self.updateLayout(transition: CACurrentMediaTime() < self.searchTransitionEnd ? .animated(duration: 0.3, curve: .spring) : .immediate)
    }

    /// Registers the list's scroller as its controllers' content scroll view (they can't find it inside a
    /// representable), which is how the tab bar sees the scroll it minimizes on (`tabBarMinimizeBehavior`).
    /// The bars' own scroll edge effects are hidden: they can't see `ListView`'s items, so the feed draws
    /// Telegram's instead.
    fileprivate func backingViewDidMoveToWindow() {
        guard self.view.window != nil else {
            return
        }
        for page in self.pages {
            page.listView.scroller.topEdgeEffect.isHidden = true
            page.listView.scroller.bottomEdgeEffect.isHidden = true
        }
        self.registerContentScrollView()
    }

    /// The selected page's scroller is the one the controllers see.
    private func registerContentScrollView() {
        guard self.view.window != nil else {
            return
        }
        let scroller = self.selectedPage.listView.scroller
        var responder: UIResponder? = self.view
        while let next = responder?.next, !(next is UIViewController) {
            responder = next
        }
        var controller = responder?.next as? UIViewController
        while let current = controller {
            current.setContentScrollView(scroller, for: .top)
            current.setContentScrollView(scroller, for: .bottom)
            controller = current.parent
            if current is UINavigationController {
                break
            }
        }
    }

    private func updateLayout(transition: ContainedViewLayoutTransition) {
        let size = self.view.bounds.size
        guard size.width > 0.0 else {
            return
        }
        let safeInsets = self.view.safeAreaInsets
        let layout = Layout(size: size, safeInsets: safeInsets, isSearchActive: self.isSearchActive)
        if layout == self.validLayout {
            return
        }
        self.validLayout = layout

        // The status bar's height, with or without the navigation bar under it.
        let statusBarHeight = self.view.window?.safeAreaInsets.top ?? safeInsets.top
        if !self.isSearchActive && safeInsets.top > statusBarHeight + 20.0 {
            self.barSafeTop = safeInsets.top
        }
        let barTop = (self.barSafeTop ?? safeInsets.top) + self.topInsetAdjustment
        // Active, the field takes the navigation bar's row (Telegram: its center on the bar's).
        self.pinnedSearchFrame = CGRect(x: 0.0, y: statusBarHeight + 0.5, width: size.width, height: self.searchHeight)

        let topInset: CGFloat
        let edgeEffectTop: CGFloat
        if self.isSearchActive {
            // The results start 8pt under the pinned field, where the spacer row hands over to the posts.
            topInset = self.pinnedSearchFrame.maxY + 8.0 - self.searchSpacerHeight
            edgeEffectTop = self.pinnedSearchFrame.maxY
            self.visibleTop = self.pinnedSearchFrame.maxY
        } else {
            topInset = barTop
            edgeEffectTop = barTop
            self.visibleTop = barTop
        }
        self.listInsets = UIEdgeInsets(top: topInset, left: 0.0, bottom: max(safeInsets.bottom, self.tabBarHeight), right: 0.0)

        self.updateEdgeEffects(size: size, topInset: edgeEffectTop, bottomInset: safeInsets.bottom, transition: transition)

        let curve: ListViewAnimationCurve
        let duration: Double
        switch transition {
        case .immediate:
            duration = 0.0
            curve = .Default(duration: nil)
        case let .animated(animationDuration, _):
            duration = animationDuration
            curve = .Spring(duration: animationDuration)
        }
        for page in self.pages {
            page.listView.transaction(
                deleteIndices: [],
                insertIndicesAndItems: [],
                updateIndicesAndItems: [],
                options: [.Synchronous, .LowLatency],
                scrollToItem: nil,
                updateSizeAndInsets: ListViewUpdateSizeAndInsets(size: size, insets: self.listInsets, duration: duration, curve: curve),
                stationaryItemRange: nil,
                updateOpaqueState: nil,
                completion: { [weak self, weak page] _ in
                    guard let self, let page else {
                        return
                    }
                    self.updateStickyAvatars(page: page, transition: .immediate)
                }
            )
        }
        self.updatePageFrames(transition: transition)
        for page in self.pages where !page.didSetupItems {
            page.didSetupItems = true
            // The page on screen first, at once; the others off the main thread.
            let isSelected = page === self.selectedPage
            self.setItems(page: page, animated: false, previousPosts: [], modeChanged: false, synchronous: isSelected)
        }
    }

    // MARK: Items

    /// Shows each page's posts in `mode`, page `selectedPage` on screen. A new mode morphs every row of the
    /// page on screen in place, keeping the top visible post where it is; posts coming and going (search)
    /// fade. Another page (the "For you" / "Added" segments) slides in as a swipe would bring it. A refresh
    /// (`refreshing`: a new mix, a reload) plays on the page on screen even with the same posts: the old ones
    /// sink away and the new ones come in from the top, one after another. Pages off screen change without
    /// animation, laid out off the main thread.
    public func update(pages: [[NewsFeedPost]], selectedPage: Int, mode: NewsFeedMode, animated: Bool, refreshing: Bool = false) {
        let modeChanged = mode != self.mode
        self.mode = mode
        let selectedIndex = max(0, min(self.pages.count - 1, selectedPage))
        let pageChanged = selectedIndex != self.selectedIndex
        for (index, posts) in pages.prefix(self.pages.count).enumerated() {
            let page = self.pages[index]
            let previousPosts = page.posts
            let isOnScreen = index == self.selectedIndex
            if previousPosts == posts && !modeChanged && !(refreshing && isOnScreen) {
                continue
            }
            page.posts = posts
            guard page.didSetupItems else {
                continue
            }
            if isOnScreen && animated && !pageChanged {
                if !modeChanged, refreshing, !self.isSearchActive, self.view.window != nil {
                    self.refreshFeed(page: page, previousPosts: previousPosts)
                } else {
                    self.setItems(page: page, animated: true, previousPosts: previousPosts, modeChanged: modeChanged)
                }
            } else {
                // The page about to slide in is laid out at once, so it slides in full.
                self.setItems(page: page, animated: false, previousPosts: previousPosts, modeChanged: modeChanged, synchronous: index == selectedIndex)
            }
        }
        if pageChanged {
            self.selectPage(selectedIndex, animated: animated && self.view.window != nil)
        }
    }

    /// After Telegram's News refresh, without its gaps: there the old posts fall off the bottom of the screen and
    /// the screen stays empty for a moment before the new ones unblur in from the top. Here the old posts (a
    /// snapshot) only sink 40pt as they fade, while the new ones, laid out at once from the top of the feed,
    /// already come in: each visible post from a 12pt lift and a 10pt blur, 50 ms after the one above it. All
    /// presentation-only, on the posts' layers, so ListView never sees it.
    ///
    /// The new posts are laid out off the main thread, the snapshot standing still over the old ones meanwhile,
    /// and it all starts once they're in: laid out synchronously, the refresh held the main thread ~40 ms right
    /// as the tuning panel's wave reached the feed, a visible hitch in the wave (measured on the simulator).
    ///
    /// The snapshot sits on the feed's white: on its clear background, a frame of the new layout underneath (the
    /// kept posts' nodes moving to their new places) showed through as the whole feed doubled, ~0.2 s before the
    /// refresh started.
    private func refreshFeed(page: NewsFeedPage, previousPosts: [NewsFeedPost]) {
        let listView = page.listView.view
        var snapshot: UIView?
        if let image = listView.snapshotView(afterScreenUpdates: false) {
            let cover = UIView(frame: listView.frame)
            cover.backgroundColor = self.backgroundColor
            cover.isUserInteractionEnabled = false
            image.frame = cover.bounds
            cover.addSubview(image)
            self.view.insertSubview(cover, aboveSubview: listView)
            snapshot = cover
        }
        self.setItems(page: page, animated: false, previousPosts: previousPosts, modeChanged: false, scrollToTop: true, synchronous: false) { [weak self, weak page] in
            if let snapshot {
                UIView.animate(withDuration: 0.3, delay: 0.0, options: [.curveEaseIn]) {
                    snapshot.transform = CGAffineTransform(translationX: 0.0, y: 40.0)
                    snapshot.alpha = 0.0
                } completion: { _ in
                    snapshot.removeFromSuperview()
                }
            }
            if let page {
                self?.cascadeVisiblePosts(page: page)
            }
        }
    }

    private func cascadeVisiblePosts(page: NewsFeedPage) {
        // Every post on screen, the ones under the bars too: ListView's visible nodes stop at its insets, and the
        // post behind the tab bar stood still while the rest came in.
        var nodes: [ASDisplayNode] = []
        let screen = self.bounds
        page.listView.forEachItemNode { node in
            if node is NewsFeedItemNode, node.frame.intersects(screen) {
                nodes.append(node)
            }
        }
        nodes.sort { $0.frame.minY < $1.frame.minY }
        let now = CACurrentMediaTime()
        for (index, node) in nodes.enumerated() {
            let layer = node.layer
            let begin = now + 0.06 + Double(index) * 0.05
            let duration = 0.4

            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.0
            fade.toValue = 1.0
            fade.duration = duration * 0.7
            fade.beginTime = begin
            fade.fillMode = .backwards
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(fade, forKey: "feedRefreshFade")

            let lift = CASpringAnimation(keyPath: "transform.translation.y")
            lift.fromValue = -12.0
            lift.toValue = 0.0
            lift.isAdditive = true
            lift.mass = 1.0
            lift.stiffness = 555.027
            lift.damping = 47.118
            lift.duration = lift.settlingDuration
            lift.beginTime = begin
            lift.fillMode = .backwards
            layer.add(lift, forKey: "feedRefreshLift")

            // The blur filter only for the animation's length: a resting filter would keep the post offscreen.
            if let blur = CALayer.blur() {
                blur.setValue(0.0 as NSNumber, forKey: "inputRadius")
                layer.filters = [blur]
                let unblur = CABasicAnimation(keyPath: "filters.gaussianBlur.inputRadius")
                unblur.fromValue = 10.0
                unblur.toValue = 0.0
                unblur.duration = duration
                unblur.beginTime = begin
                unblur.fillMode = .backwards
                unblur.timingFunction = CAMediaTimingFunction(name: .easeOut)
                layer.add(unblur, forKey: "feedRefreshBlur")
                DispatchQueue.main.asyncAfter(deadline: .now() + (begin - now) + duration + 0.05) { [weak layer] in
                    layer?.filters = nil
                }
            }
        }
    }

    private func toggleText(id: String, page: NewsFeedPage) {
        if page.expandedTextIds.contains(id) {
            page.expandedTextIds.remove(id)
        } else {
            page.expandedTextIds.insert(id)
        }
        guard let index = page.posts.firstIndex(where: { $0.id == id }) else {
            return
        }
        let listIndex = index + 1
        // Collapsing a post whose start has scrolled away brings its start back under the bar (Twitter's
        // "Show less" does the same), or the post would vanish above the screen.
        var scrollToItem: ListViewScrollToItem?
        if !page.expandedTextIds.contains(id) {
            page.listView.forEachVisibleItemNode { node in
                if let node = node as? NewsFeedItemNode, node.postId == id, node.frame.minY < self.visibleTop {
                    scrollToItem = ListViewScrollToItem(index: listIndex, position: .top(self.visibleTop - self.listInsets.top), animated: true, curve: .Spring(duration: 0.4), directionHint: .Up)
                }
            }
        }
        page.listView.transaction(
            deleteIndices: [],
            insertIndicesAndItems: [],
            updateIndicesAndItems: [ListViewUpdateItem(index: listIndex, previousIndex: listIndex, item: self.item(at: index, page: page), directionHint: nil)],
            options: [.AnimateInsertion, .Synchronous, .LowLatency],
            scrollToItem: scrollToItem,
            updateSizeAndInsets: nil,
            stationaryItemRange: scrollToItem == nil ? (listIndex, Int.max) : nil,
            updateOpaqueState: nil,
            completion: { [weak self, weak page] _ in
                guard let self, let page else {
                    return
                }
                self.updateStickyAvatars(page: page, transition: .immediate)
                self.updateShowLess(animated: true)
            }
        )
    }

    private func item(at index: Int, page: NewsFeedPage) -> NewsFeedItem {
        let post = page.posts[index]
        return NewsFeedItem(post: post, mode: self.mode, isTextExpanded: page.expandedTextIds.contains(post.id), hasTopSeparator: index != 0, interaction: page.interaction!)
    }

    private func setItems(page: NewsFeedPage, animated: Bool, previousPosts: [NewsFeedPost], modeChanged: Bool, scrollToTop: Bool = false, synchronous: Bool? = nil, completion: (() -> Void)? = nil) {
        // Row 0 is the search field's spacer.
        let offset = 1
        var deletes: [ListViewDeleteItem] = []
        var inserts: [ListViewInsertItem] = []
        var updates: [ListViewUpdateItem] = []

        if !page.didInsertHeader {
            page.didInsertHeader = true
            inserts.append(ListViewInsertItem(index: 0, previousIndex: nil, item: NewsFeedHeaderItem(height: self.searchSpacerHeight), directionHint: nil))
        }

        // Telegram's `mergeListsStableWithUpdates`: posts kept in the same order stay, and are updated only if
        // they changed (another mode, the separator they lose or gain at the top); anything else is removed
        // and inserted. Re-laying out every kept post on every keystroke of a search was most of its lag.
        let previousIds = previousPosts.map(\.id)
        let ids = page.posts.map(\.id)
        let kept = Set(previousIds).intersection(ids)
        let keptInPreviousOrder = previousIds.filter { kept.contains($0) }
        let keptInNewOrder = ids.filter { kept.contains($0) }
        let canUpdateInPlace = keptInPreviousOrder == keptInNewOrder

        for (index, id) in previousIds.enumerated().reversed() where !canUpdateInPlace || !kept.contains(id) {
            deletes.append(ListViewDeleteItem(index: index + offset, directionHint: nil))
        }
        let previousIndexById = Dictionary(uniqueKeysWithValues: previousIds.enumerated().map { ($1, $0) })
        for index in 0 ..< page.posts.count {
            let id = ids[index]
            if canUpdateInPlace, let previousIndex = previousIndexById[id] {
                let changed = modeChanged || previousPosts[previousIndex] != page.posts[index] || (previousIndex == 0) != (index == 0)
                if changed {
                    updates.append(ListViewUpdateItem(index: index + offset, previousIndex: previousIndex + offset, item: self.item(at: index, page: page), directionHint: nil))
                }
            } else {
                // A kept post in a new order moves: with its previous index, ListView hands the insert the
                // post's existing node instead of making and decoding a new one.
                let previousIndex = previousIndexById[id].map { $0 + offset }
                inserts.append(ListViewInsertItem(index: index + offset, previousIndex: previousIndex, item: self.item(at: index, page: page), directionHint: nil))
            }
        }

        // The first fill and a mode switch (its morph keeps the top post in place) lay out synchronously;
        // new results (search, "For you" / "Added") lay out off the main thread and fade in when ready, as
        // Telegram's search results do (`.AnimateInsertion` only, no `.Synchronous`): typing never waits
        // for the rows. A refresh decides for itself (`synchronous`).
        var options: ListViewDeleteAndInsertOptions = []
        if synchronous ?? (!animated || modeChanged) {
            options.formUnion([.Synchronous, .LowLatency])
        }
        if animated {
            options.insert(modeChanged ? .AnimateInsertion : .AnimateAlpha)
        }
        // A mode switch keeps the post at the top of the screen where it is (below the search field,
        // which keeps its place too).
        var stationaryItemRange: (Int, Int)?
        if modeChanged, let firstVisible = page.listView.displayedItemRange.visibleRange?.firstIndex {
            stationaryItemRange = (firstVisible, Int.max)
        }

        page.listView.transaction(
            deleteIndices: deletes,
            insertIndicesAndItems: inserts,
            updateIndicesAndItems: updates,
            options: options,
            // Animated, if only for 10 ms: a non-animated scroll to the top from far down left the first rows
            // under the bar.
            scrollToItem: scrollToTop ? ListViewScrollToItem(index: 0, position: .top(0.0), animated: true, curve: .Default(duration: 0.01), directionHint: .Up) : nil,
            updateSizeAndInsets: nil,
            stationaryItemRange: stationaryItemRange,
            updateOpaqueState: nil,
            completion: { [weak self, weak page] _ in
                if let self, let page {
                    self.updateStickyAvatars(page: page, transition: .immediate)
                    self.updateSearchPosition(transition: .immediate)
                    self.updateTopEdgeEffect(transition: .immediate)
                }
                completion?()
            }
        )
    }

    /// Scrolls back to the search field (a tap on the selected tab).
    public func scrollToTop() {
        self.selectedPage.listView.transaction(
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

    /// Opens a post's text as "Show more" does (debug: `-newsFeedShowMore id`).
    public func debugShowMore(id: String) {
        self.toggleText(id: id, page: self.selectedPage)
    }

    /// Scrolls by `distance` through the scroller, as a drag would (debug: `-newsFeedScroll N`).
    public func debugScroll(by distance: CGFloat) {
        let scroller = self.selectedPage.listView.scroller
        scroller.setContentOffset(CGPoint(x: 0.0, y: scroller.contentOffset.y + distance), animated: true)
    }

    // MARK: Sticky avatars

    /// The expanded avatars stick under the bar (or the pinned search field) while their post scrolls
    /// (Telegram's sticky headers, done by the rows themselves so the avatar stays one node through the
    /// compact ↔ expanded morph).
    private func updateStickyAvatars(page: NewsFeedPage, transition: ContainedViewLayoutTransition) {
        let top = self.visibleTop
        page.listView.forEachItemNode { node in
            if let node = node as? NewsFeedItemNode {
                node.updateVisibleTop(top - node.frame.minY, transition: transition)
            }
        }
    }
}

/// `NewsFeedNode`'s view (`ListViewBackingView`): hands its layout, safe area and window changes to the node.
private final class NewsFeedBackingView: UIView {
    weak var target: NewsFeedNode?

    override func layoutSubviews() {
        super.layoutSubviews()
        self.target?.backingViewLayout()
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        self.target?.backingViewLayout()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        self.target?.backingViewDidMoveToWindow()
    }
}
