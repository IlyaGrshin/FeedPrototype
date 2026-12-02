import Foundation
import UIKit
import Display

/// Telegram's iOS 26 tab bar (`TelegramUI/Components/TabBarComponent`, `TabBarLayout`), ported for the News
/// prototype: the tabs on a glass capsule (64pt: 56pt items, 4pt inset), the selection drawn by UIKit's liquid
/// lens (`LiquidLensView`), which lifts under the finger, follows a drag across the tabs and settles on the tab
/// let go of. Minimized (the feed scrolled down) it collapses as Telegram's bar does when its search opens: the
/// tabs fold into a 48pt circle showing the selected one, the others fading out, the lens collapsed, the glass
/// morphing with the frame; a tap on the circle expands it again.
///
/// Telegram dependencies replaced: ComponentFlow (`ComponentTransition` → `ContainedViewLayoutTransition`), its
/// `ItemComponent` (Lottie icons, `UITabBarItem` listeners) by `NewsTabBarItemView`, the theme by the day
/// theme's colors (`PresentationThemeRootTabBar`: text black 0.8, selected #0088FF, badge #FF3B30).
public final class NewsTabBarView: UIView {
    public struct Item {
        public let id: AnyHashable
        public let title: String
        public let image: UIImage
        /// Glyphs take the tint; photos (the Settings avatar) keep their colors.
        public let isTemplate: Bool
        public let badge: String?

        public init(id: AnyHashable, title: String, image: UIImage, isTemplate: Bool = true, badge: String? = nil) {
            self.id = id
            self.title = title
            self.image = image
            self.isTemplate = isTemplate
            self.badge = badge
        }
    }

    /// A tab was chosen (tap or drag), or the minimized circle was tapped (`expand`).
    public var select: (AnyHashable) -> Void = { _ in }
    public var expand: () -> Void = {}

    public static let barHeight: CGFloat = tabBarItemLength + tabBarInnerInset * 2.0
    public static let minimizedSize: CGFloat = 48.0

    private let backgroundContainer: UIVisualEffectView
    private let tabsContainerView: UIView
    private let liquidLensView: LiquidLensView
    private var itemViews: [AnyHashable: NewsTabBarItemView] = [:]
    private var selectedItemViews: [AnyHashable: NewsTabBarItemView] = [:]

    private var items: [Item] = []
    private var selectedId: AnyHashable?
    private var isMinimized = false
    private var itemFrames: [CGRect] = []

    /// Along the bar: where the drag started, where the lens is now, the item's length, the item under the finger.
    private var selectionGestureState: (start: CGFloat, current: CGFloat, itemLength: CGFloat, itemId: AnyHashable)?

    override public init(frame: CGRect) {
        // Telegram's `GlassBackgroundContainerView`: the glass shapes in it merge (spacing 7).
        let containerEffect = UIGlassContainerEffect()
        containerEffect.spacing = 7.0
        self.backgroundContainer = UIVisualEffectView(effect: containerEffect)
        self.tabsContainerView = UIView()
        self.liquidLensView = LiquidLensView()

        super.init(frame: frame)

        self.traitOverrides.verticalSizeClass = .compact
        self.traitOverrides.horizontalSizeClass = .compact

        self.addSubview(self.backgroundContainer)
        self.backgroundContainer.contentView.addSubview(self.tabsContainerView)
        self.tabsContainerView.addSubview(self.liquidLensView)

        let recognizer = TabSelectionRecognizer(target: self, action: #selector(self.onTabSelectionGesture(_:)))
        self.tabsContainerView.addGestureRecognizer(recognizer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Only the tabs take touches; the rest of the strip lets them through to the content. Inside the tabs the
    /// touch goes to the deepest view, the glass (as in Telegram), so its interactive effect stretches and
    /// bounces under the finger; the selection recognizer on the tabs' container still sees it.
    override public func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let local = self.convert(point, to: self.tabsContainerView)
        if self.tabsContainerView.bounds.contains(local) {
            return super.hitTest(point, with: event) ?? self.tabsContainerView
        }
        return nil
    }

    // MARK: Gesture (`TabBarComponent.View.onTabSelectionGesture`)

    @objc private func onTabSelectionGesture(_ recognizer: TabSelectionRecognizer) {
        switch recognizer.state {
        case .began:
            if self.isMinimized {
                return
            }
            if let index = self.itemIndex(at: recognizer.location(in: self.tabsContainerView)) {
                let frame = self.itemFrames[index]
                let start = frame.minX - tabBarInnerInset
                self.selectionGestureState = (start, start, frame.width, self.items[index].id)
                self.update(transition: .animated(duration: 0.4, curve: .spring))
            }
        case .changed:
            if self.isMinimized {
                return
            }
            if var state = self.selectionGestureState {
                state.current = state.start + recognizer.translation(in: self).x
                if let index = self.itemIndex(at: recognizer.location(in: self.tabsContainerView)) {
                    state.itemId = self.items[index].id
                }
                self.selectionGestureState = state
                self.update(transition: .immediate)
            }
        case .ended, .cancelled:
            if self.isMinimized {
                if case .ended = recognizer.state {
                    self.expand()
                }
                return
            }
            if let state = self.selectionGestureState {
                self.selectionGestureState = nil
                if case .ended = recognizer.state {
                    self.selectedId = state.itemId
                    self.select(state.itemId)
                }
                self.update(transition: .animated(duration: 0.4, curve: .spring))
            }
        default:
            break
        }
    }

    private func itemIndex(at point: CGPoint) -> Int? {
        return tabBarItemIndex(at: point, itemFrames: self.itemFrames)
    }

    // MARK: Layout (`TabBarComponent.View.update`, horizontal)

    public func update(items: [Item], selectedId: AnyHashable, isMinimized: Bool, animated: Bool) {
        let changed = self.selectedId != selectedId || self.isMinimized != isMinimized || self.items.map(\.id) != items.map(\.id) || self.items.map(\.badge) != items.map(\.badge)
        self.items = items
        self.selectedId = selectedId
        self.isMinimized = isMinimized
        if changed || self.itemViews.isEmpty {
            self.update(transition: animated ? .animated(duration: 0.45, curve: .spring) : .immediate)
        }
    }

    override public func layoutSubviews() {
        super.layoutSubviews()
        self.update(transition: .immediate)
    }

    /// The expanded bar's width for the screen: 4 + 89 per tab + 4, as the system's (275pt for three).
    private var tabsSize: CGSize {
        return CGSize(width: tabBarInnerInset * 2.0 + CGFloat(self.items.count) * 89.0, height: NewsTabBarView.barHeight)
    }

    private func update(transition: ContainedViewLayoutTransition) {
        guard !self.items.isEmpty, self.bounds.width > 0.0 else {
            return
        }
        let tabsSize = self.tabsSize
        let itemLength = (tabsSize.width - tabBarInnerInset * 2.0) / CGFloat(self.items.count)
        self.itemFrames = self.items.indices.map { index in
            CGRect(x: tabBarInnerInset + CGFloat(index) * itemLength, y: tabBarInnerInset, width: itemLength, height: tabBarItemLength)
        }

        var selectedItemFrame: CGRect?
        var validIds = Set<AnyHashable>()
        for (index, item) in self.items.enumerated() {
            validIds.insert(item.id)
            var itemFrame = self.itemFrames[index]
            var itemTransition = transition

            let itemView: NewsTabBarItemView
            let selectedItemView: NewsTabBarItemView
            if let current = self.itemViews[item.id], let currentSelected = self.selectedItemViews[item.id] {
                itemView = current
                selectedItemView = currentSelected
            } else {
                itemTransition = .immediate
                itemView = NewsTabBarItemView()
                selectedItemView = NewsTabBarItemView()
                itemView.isUserInteractionEnabled = false
                selectedItemView.isUserInteractionEnabled = false
                self.itemViews[item.id] = itemView
                self.selectedItemViews[item.id] = selectedItemView
                self.liquidLensView.contentView.addSubview(itemView)
                self.liquidLensView.selectedContentView.addSubview(selectedItemView)
            }
            itemView.update(item: item, isSelected: false)
            selectedItemView.update(item: item, isSelected: true)

            let isSelected = (self.selectionGestureState?.itemId ?? self.selectedId) == item.id
            if self.selectedId == item.id {
                selectedItemFrame = itemFrame
            }

            // Minimized (Telegram's active search): the selected tab centered in the circle, the rest fading out.
            let alpha: CGFloat
            if self.isMinimized {
                if self.selectedId == item.id {
                    itemFrame.origin.x = floor((NewsTabBarView.minimizedSize - itemFrame.width) * 0.5)
                    itemFrame.origin.y = floor((NewsTabBarView.minimizedSize - itemFrame.height) * 0.5)
                    alpha = 1.0
                } else {
                    alpha = 0.0
                }
            } else {
                alpha = 1.0
            }
            let alphaTransition: ContainedViewLayoutTransition = transition.isAnimated ? .animated(duration: 0.25, curve: .easeInOut) : .immediate
            alphaTransition.updateAlpha(layer: itemView.layer, alpha: alpha)
            alphaTransition.updateAlpha(layer: selectedItemView.layer, alpha: alpha)
            itemView.setTitleHidden(self.isMinimized, transition: alphaTransition)
            selectedItemView.setTitleHidden(self.isMinimized, transition: alphaTransition)

            itemTransition.updateFrame(view: itemView, frame: itemFrame)
            itemTransition.updatePosition(layer: selectedItemView.layer, position: CGPoint(x: itemFrame.midX, y: itemFrame.midY))
            itemTransition.updateBounds(layer: selectedItemView.layer, bounds: CGRect(origin: CGPoint(), size: itemFrame.size))
            // The lifted lens magnifies the tab under it.
            itemTransition.updateTransformScale(layer: selectedItemView.layer, scale: (self.selectionGestureState != nil && isSelected) ? 1.15 : 1.0)
        }
        for (id, view) in self.itemViews where !validIds.contains(id) {
            view.removeFromSuperview()
            self.selectedItemViews[id]?.removeFromSuperview()
            self.itemViews[id] = nil
            self.selectedItemViews[id] = nil
        }

        // Expanded: the capsule centered at the bottom of the strip. Minimized: the circle at x 28, on the same
        // center line (where the system's minimized tab bar puts it).
        var tabsFrame = CGRect(x: floor((self.bounds.width - tabsSize.width) * 0.5), y: self.bounds.height - tabsSize.height, width: tabsSize.width, height: tabsSize.height)
        var lensSize = tabsSize
        var lensSelectionFrame = tabBarLensSelectionFrame(barSize: tabsSize, selectedItemFrame: selectedItemFrame, drag: self.selectionGestureState.map { (origin: $0.current, itemLength: $0.itemLength) })
        if self.isMinimized {
            let size = NewsTabBarView.minimizedSize
            tabsFrame = CGRect(x: 28.0, y: tabsFrame.midY - size * 0.5, width: size, height: size)
            lensSize = CGSize(width: size, height: size)
            lensSelectionFrame = CGRect(x: 0.0, y: 0.0, width: size, height: size)
        }

        transition.updateFrame(view: self.backgroundContainer, frame: self.bounds)
        transition.updateFrame(view: self.tabsContainerView, frame: tabsFrame)
        transition.updateFrame(view: self.liquidLensView, frame: CGRect(origin: CGPoint(), size: tabsSize))
        self.liquidLensView.update(size: lensSize, selectionOrigin: lensSelectionFrame.origin, selectionSize: lensSelectionFrame.size, inset: tabBarInnerInset, isDark: false, isLifted: self.selectionGestureState != nil, isCollapsed: self.isMinimized, transition: transition)
    }
}

// MARK: - Layout (`TabBarLayout`, horizontal)

let tabBarItemLength: CGFloat = 56.0
let tabBarInnerInset: CGFloat = 4.0

/// The lens's frame: around the selected tab (at least 1.2× as wide as tall), or following a drag.
func tabBarLensSelectionFrame(barSize: CGSize, selectedItemFrame: CGRect?, drag: (origin: CGFloat, itemLength: CGFloat)?) -> CGRect {
    var origin: CGFloat
    let length: CGFloat
    if let drag {
        origin = drag.origin
        length = drag.itemLength + tabBarInnerInset * 2.0
    } else if var itemFrame = selectedItemFrame {
        if itemFrame.width < itemFrame.height {
            itemFrame = itemFrame.insetBy(dx: floor((itemFrame.height * 1.2 - itemFrame.width) * -0.5), dy: 0.0)
        }
        origin = itemFrame.minX - tabBarInnerInset
        length = itemFrame.width + tabBarInnerInset * 2.0
    } else {
        origin = 0.0
        length = tabBarItemLength
    }
    origin = max(0.0, min(origin, barSize.width - length))
    return CGRect(x: origin, y: 0.0, width: length, height: barSize.height)
}

/// The tab under a point, or the nearest one along the bar.
func tabBarItemIndex(at point: CGPoint, itemFrames: [CGRect]) -> Int? {
    var closest: (index: Int, distance: CGFloat)?
    for (index, frame) in itemFrames.enumerated() {
        if frame.contains(point) {
            return index
        }
        let distance = abs(point.x - frame.midX)
        if let closestValue = closest {
            if distance < closestValue.distance {
                closest = (index, distance)
            }
        } else {
            closest = (index, distance)
        }
    }
    return closest?.index
}

// MARK: - Item (`TabBarComponent`'s `ItemComponent`)

/// A tab: the icon 3pt from the top, the semibold 10 title 8pt above the bottom, the badge (regular 13 on
/// #FF3B30) at the icon's top right. Two of each are shown: plain under the lens's content, tinted in its
/// lifted content.
final class NewsTabBarItemView: UIView {
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private var badgeView: UILabel?
    private var item: NewsTabBarView.Item?
    private var isSelected = false
    private var isTitleHidden = false

    private static let textColor = UIColor(rgb: 0x000000, alpha: 0.8)
    private static let selectedColor = UIColor(rgb: 0x0088FF)

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.iconView.contentMode = .scaleAspectFit
        self.titleLabel.font = UIFont.systemFont(ofSize: 10.0, weight: .semibold)
        self.titleLabel.textAlignment = .center
        self.addSubview(self.iconView)
        self.addSubview(self.titleLabel)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(item: NewsTabBarView.Item, isSelected: Bool) {
        self.item = item
        self.isSelected = isSelected
        let color = isSelected ? NewsTabBarItemView.selectedColor : NewsTabBarItemView.textColor
        if item.isTemplate {
            self.iconView.image = item.image.withRenderingMode(.alwaysTemplate)
            self.iconView.tintColor = color
        } else {
            self.iconView.image = item.image.withRenderingMode(.alwaysOriginal)
        }
        self.titleLabel.text = item.title
        self.titleLabel.textColor = color

        if let badge = item.badge, !badge.isEmpty {
            let badgeView: UILabel
            if let current = self.badgeView {
                badgeView = current
            } else {
                badgeView = UILabel()
                badgeView.font = UIFont.systemFont(ofSize: 13.0)
                badgeView.textColor = .white
                badgeView.textAlignment = .center
                badgeView.backgroundColor = UIColor(rgb: 0xFF3B30)
                badgeView.clipsToBounds = true
                self.badgeView = badgeView
                self.addSubview(badgeView)
            }
            badgeView.text = badge
        } else {
            self.badgeView?.removeFromSuperview()
            self.badgeView = nil
        }
        self.setNeedsLayout()
    }

    /// Minimized, only the icon shows, centered (Telegram's compact item).
    func setTitleHidden(_ isHidden: Bool, transition: ContainedViewLayoutTransition) {
        guard self.isTitleHidden != isHidden else {
            return
        }
        self.isTitleHidden = isHidden
        transition.updateAlpha(layer: self.titleLabel.layer, alpha: isHidden ? 0.0 : 1.0)
        if let badgeView = self.badgeView {
            transition.updateAlpha(layer: badgeView.layer, alpha: isHidden ? 0.0 : 1.0)
        }
        transition.animateView {
            self.layoutSubviews()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = self.bounds.size
        // Telegram's icons are 48pt Lottie canvases at y -4 with the glyph in the middle, so a glyph's center is
        // at y 20 over the title (8pt from the bottom); the account photo is a 31pt image with a 3pt inset at
        // y 3, a 25pt circle centered at 18.5 (`ItemComponent`, `PeerInfoScreen`'s `accountTabBarAvatar`).
        let isPhoto = self.item?.isTemplate == false
        let iconSize = isPhoto ? CGSize(width: 25.0, height: 25.0) : CGSize(width: 28.0, height: 28.0)
        let regularIconY = isPhoto ? 6.0 : 20.0 - iconSize.height * 0.5
        let iconY = self.isTitleHidden ? floor((size.height - iconSize.height) * 0.5) : regularIconY
        self.iconView.frame = CGRect(x: floor((size.width - iconSize.width) * 0.5), y: iconY, width: iconSize.width, height: iconSize.height)
        if isPhoto {
            self.iconView.layer.cornerRadius = iconSize.width * 0.5
            self.iconView.clipsToBounds = true
        }

        let titleSize = self.titleLabel.sizeThatFits(size)
        self.titleLabel.frame = CGRect(x: floor((size.width - titleSize.width) * 0.5), y: size.height - 8.0 - ceil(titleSize.height), width: ceil(titleSize.width), height: ceil(titleSize.height))

        if let badgeView = self.badgeView {
            let textSize = badgeView.sizeThatFits(CGSize(width: 100.0, height: 100.0))
            let height: CGFloat = 18.0
            let width = max(height, ceil(textSize.width) + 10.0)
            let contentWidth: CGFloat = 25.0
            badgeView.frame = CGRect(x: floor(size.width / 2.0) + contentWidth - width - 1.0, y: 5.0 + (iconY - regularIconY), width: width, height: height)
            badgeView.layer.cornerRadius = height * 0.5
        }
    }
}
