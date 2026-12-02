// Ported from Telegram-iOS submodules/TelegramUI/Components/ContextControllerImpl/Sources/
// ContextControllerActionsStackNode.swift (commit in VENDORED): the menu's glass panel and its stack of pages.
//
// Kept as upstream: action rows (`ContextControllerActionsListActionItemNode`: title/subtitle layouts, markdown,
// badge, icon column on the left, trailing icon, long press after 1 s), separators, custom items, list and custom
// pages (`ContextControllerActionsListStackItem`, `ContextControllerActionsCustomStackItem`), press-and-slide
// selection across rows (`ItemSelectionRecognizer`, select on lift), the page stack (`ContextControllerActions-
// StackNodeImpl`: push/pop with the glass resizing to the top page, the right-swipe pop in `NavigationContainer`,
// > 0.2 pops, else springs back in 0.45 s), the glass (`GlassBackgroundContainerView`) and the liquid morph out of
// the source (`LensTransitionContainer`).
// Stripped: tips (`InnerTextSelectionTipContainerNode`), reactions and reaction previews, entities/animated emoji in
// titles (`ImmediateTextNodeWithEntities` → `ImmediateTextNode`), balanced two-line titles (`BalancedText-
// Component`), Lottie/`AnimationNode` icons, `AccountContext`. `PresentationData` → `ContextMenuTheme`.
import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import Markdown
import ComponentFlow
import ComponentDisplayAdapters
import GlassBackgroundComponent
import LensTransition

public protocol ContextControllerActionsListItemNode: ASDisplayNode {
    func update(theme: ContextMenuTheme, constrainedSize: CGSize) -> (minSize: CGSize, apply: (_ size: CGSize, _ transition: ContainedViewLayoutTransition) -> Void)

    func canBeHighlighted() -> Bool
    func updateIsHighlighted(isHighlighted: Bool)
    func performAction()

    var needsPadding: Bool { get }
}

public final class ContextControllerActionsListActionItemNode: HighlightTrackingButtonNode, ContextControllerActionsListItemNode {
    private let getController: () -> ContextControllerProtocol?
    private let requestDismiss: (ContextMenuActionResult) -> Void
    private let requestUpdateAction: (AnyHashable, ContextMenuActionItem) -> Void
    private var item: ContextMenuActionItem

    private let titleLabelNode: ImmediateTextNode
    private let subtitleNode: ImmediateTextNode
    private let iconNode: ASImageNode
    private let additionalIconNode: ASImageNode
    /// The system layout's leading checkmark (not in Telegram).
    private let checkNode: ASImageNode
    private var badgeIconNode: ASImageNode?

    private var currentBadge: (badge: ContextMenuActionBadge, image: UIImage)?

    private var iconDisposable: Disposable?

    public let needsPadding: Bool = true

    public init(
        getController: @escaping () -> ContextControllerProtocol?,
        requestDismiss: @escaping (ContextMenuActionResult) -> Void,
        requestUpdateAction: @escaping (AnyHashable, ContextMenuActionItem) -> Void,
        item: ContextMenuActionItem
    ) {
        self.getController = getController
        self.requestDismiss = requestDismiss
        self.requestUpdateAction = requestUpdateAction
        self.item = item

        self.titleLabelNode = ImmediateTextNode()
        self.titleLabelNode.isAccessibilityElement = false
        self.titleLabelNode.displaysAsynchronously = false

        self.subtitleNode = ImmediateTextNode()
        self.subtitleNode.isAccessibilityElement = false
        self.subtitleNode.displaysAsynchronously = false
        self.subtitleNode.isUserInteractionEnabled = false

        self.iconNode = ASImageNode()
        self.iconNode.isAccessibilityElement = false
        self.iconNode.isUserInteractionEnabled = false

        self.additionalIconNode = ASImageNode()
        self.additionalIconNode.isAccessibilityElement = false
        self.additionalIconNode.isUserInteractionEnabled = false

        self.checkNode = ASImageNode()
        self.checkNode.isAccessibilityElement = false
        self.checkNode.isUserInteractionEnabled = false

        super.init()

        self.isAccessibilityElement = true
        self.accessibilityLabel = item.text
        self.accessibilityTraits = [.button]

        self.addSubnode(self.titleLabelNode)
        self.addSubnode(self.subtitleNode)
        self.addSubnode(self.iconNode)
        self.addSubnode(self.additionalIconNode)
        self.addSubnode(self.checkNode)

        self.isEnabled = self.canBeHighlighted()

        self.highligthedChanged = { [weak self] highlighted in
            guard let strongSelf = self else {
                return
            }
            if highlighted {
                strongSelf.startTimer()
            } else {
                strongSelf.invalidateTimer()
            }
        }

        self.addTarget(self, action: #selector(self.pressed), forControlEvents: .touchUpInside)
    }

    deinit {
        self.iconDisposable?.dispose()
    }

    private var timer: SwiftSignalKit.Timer?
    private func startTimer() {
        self.invalidateTimer()

        self.timer = SwiftSignalKit.Timer(timeout: 1.0, repeat: false, completion: { [weak self] in
            guard let self else {
                return
            }
            self.invalidateTimer()
            self.longPressed()
        }, queue: Queue.mainQueue())
        self.timer?.start()
    }

    private func invalidateTimer() {
        self.timer?.invalidate()
        self.timer = nil
    }

    public override func didLoad() {
        super.didLoad()

        self.view.isExclusiveTouch = true
    }

    @objc private func pressed() {
        self.invalidateTimer()

        self.item.action?(ContextMenuActionItem.Action(
            controller: self.getController(),
            dismissWithResult: { [weak self] result in
                guard let strongSelf = self else {
                    return
                }
                strongSelf.requestDismiss(result)
            },
            updateAction: { [weak self] id, updatedAction in
                guard let strongSelf = self else {
                    return
                }
                strongSelf.requestUpdateAction(id, updatedAction)
            }
        ))
    }

    private func longPressed() {
        self.touchesCancelled(nil, with: nil)

        self.item.longPressAction?(ContextMenuActionItem.Action(
            controller: self.getController(),
            dismissWithResult: { [weak self] result in
                guard let strongSelf = self else {
                    return
                }
                strongSelf.requestDismiss(result)
            },
            updateAction: { [weak self] id, updatedAction in
                guard let strongSelf = self else {
                    return
                }
                strongSelf.requestUpdateAction(id, updatedAction)
            }
        ))
    }

    public func canBeHighlighted() -> Bool {
        return self.item.action != nil
    }

    public func updateIsHighlighted(isHighlighted: Bool) {
    }

    public func performAction() {
        self.pressed()
    }

    public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if self.titleLabelNode.tapAttributeAction != nil {
            if let result = self.titleLabelNode.hitTest(self.view.convert(point, to: self.titleLabelNode.view), with: event) {
                return result
            }
        }

        return super.hitTest(point, with: event)
    }

    public func setItem(item: ContextMenuActionItem) {
        self.item = item
        self.accessibilityLabel = item.text
    }

    public func update(theme: ContextMenuTheme, constrainedSize: CGSize) -> (minSize: CGSize, apply: (_ size: CGSize, _ transition: ContainedViewLayoutTransition) -> Void) {
        let sideInset: CGFloat = 18.0
        let verticalInset: CGFloat = 11.0
        let titleSubtitleSpacing: CGFloat = 1.0
        let iconSideInset: CGFloat = 20.0
        let standardIconWidth: CGFloat = 32.0
        let iconSpacing: CGFloat = 8.0

        // The system iOS 26 menu row (`ContextMenuTheme.ItemLayout.system`), measured at 3x on a SwiftUI `Menu`
        // 250pt wide: checkmark centered 83 px from the menu's edge, icons 165.5 px, title ink at 243 px (the
        // label's frame 2pt before its ink, as Telegram's title at 60pt inks at 62pt).
        let isSystemLayout = theme.itemLayout == .system
        let systemCheckCenterX: CGFloat = 83.0 / 3.0
        let systemIconCenterX: CGFloat = 165.5 / 3.0
        let systemTitleX: CGFloat = 237.0 / 3.0

        var forcedHeight: CGFloat?
        var titleVerticalOffset: CGFloat?
        let titleFont: UIFont
        let titleBoldFont: UIFont
        switch self.item.textFont {
        case let .custom(font, height, verticalOffset):
            titleFont = font
            titleBoldFont = font
            forcedHeight = height
            titleVerticalOffset = verticalOffset
        case .small:
            let smallTextFont = Font.regular(floor(theme.baseFontSize * 14.0 / 17.0))
            titleFont = smallTextFont
            titleBoldFont = Font.semibold(floor(theme.baseFontSize * 14.0 / 17.0))
        case .regular:
            titleFont = Font.regular(theme.baseFontSize)
            titleBoldFont = Font.semibold(theme.baseFontSize)
        }

        let subtitleFont = Font.regular(theme.baseFontSize * 14.0 / 17.0)
        var subtitleColor: UIColor
        switch self.item.textColor {
        case .destructive:
            subtitleColor = theme.destructiveColor
        default:
            subtitleColor = theme.secondaryColor
        }

        var subtitle: NSAttributedString?
        switch self.item.textLayout {
        case .singleLine:
            self.titleLabelNode.maximumNumberOfLines = 1
        case .twoLinesMax:
            self.titleLabelNode.maximumNumberOfLines = 2
        case let .secondLineWithValue(subtitleValue):
            self.titleLabelNode.maximumNumberOfLines = 1
            subtitle = NSAttributedString(
                string: subtitleValue,
                font: subtitleFont,
                textColor: subtitleColor
            )
        case let .secondLineWithAttributedValue(subtitleValue):
            self.titleLabelNode.maximumNumberOfLines = 1
            self.subtitleNode.maximumNumberOfLines = 3
            let mutableString = subtitleValue.mutableCopy() as! NSMutableAttributedString
            mutableString.addAttribute(.foregroundColor, value: subtitleColor, range: NSRange(location: 0, length: mutableString.length))
            mutableString.addAttribute(.font, value: subtitleFont, range: NSRange(location: 0, length: mutableString.length))
            subtitle = mutableString
        case .multiline:
            self.titleLabelNode.maximumNumberOfLines = 0
            self.titleLabelNode.lineSpacing = 0.1
        }

        let titleColor: UIColor
        switch self.item.textColor {
        case .primary:
            titleColor = theme.primaryColor
        case .destructive:
            titleColor = theme.destructiveColor
        case .disabled:
            titleColor = theme.primaryColor.withMultipliedAlpha(0.4)
        }

        if self.item.parseMarkdown {
            let attributedText = parseMarkdownIntoAttributedString(
                self.item.text,
                attributes: MarkdownAttributes(
                    body: MarkdownAttributeSet(font: titleFont, textColor: titleColor),
                    bold: MarkdownAttributeSet(font: titleBoldFont, textColor: titleColor),
                    link: MarkdownAttributeSet(font: titleBoldFont, textColor: theme.accentColor),
                    linkAttribute: { value in return ("URL", value) }
                )
            )

            self.titleLabelNode.isHidden = false
            self.titleLabelNode.attributedText = attributedText
            self.titleLabelNode.linkHighlightColor = theme.accentColor.withMultipliedAlpha(0.5)
            self.titleLabelNode.highlightAttributeAction = { attributes in
                if let _ = attributes[NSAttributedString.Key(rawValue: "URL")] {
                    return NSAttributedString.Key(rawValue: "URL")
                } else {
                    return nil
                }
            }
            self.titleLabelNode.tapAttributeAction = { [weak item] attributes, _ in
                if let _ = attributes[NSAttributedString.Key(rawValue: "URL")] {
                    item?.textLinkAction()
                }
            }
        } else {
            self.titleLabelNode.attributedText = NSAttributedString(
                string: self.item.text,
                font: titleFont,
                textColor: titleColor)
        }

        self.titleLabelNode.isUserInteractionEnabled = self.titleLabelNode.tapAttributeAction != nil && self.item.action == nil

        self.subtitleNode.attributedText = subtitle

        var iconSize: CGSize?
        if let iconSource = self.item.iconSource {
            iconSize = iconSource.size
            self.iconNode.cornerRadius = iconSource.cornerRadius
            self.iconNode.contentMode = iconSource.contentMode
            self.iconNode.clipsToBounds = true
            if self.iconDisposable == nil {
                self.iconDisposable = (iconSource.signal |> deliverOnMainQueue).start(next: { [weak self] image in
                    guard let strongSelf = self else {
                        return
                    }
                    strongSelf.iconNode.image = image
                }).strict()
            }
        } else if let image = self.iconNode.image {
            iconSize = image.size
        } else {
            let iconImage = self.item.icon(theme)
            self.iconNode.image = iconImage
            iconSize = iconImage?.size
        }

        let additionalIcon = self.item.additionalLeftIcon?(theme)
        var additionalIconSize: CGSize?
        self.additionalIconNode.image = additionalIcon

        if let additionalIcon {
            additionalIconSize = additionalIcon.size
        }

        let badgeSize: CGSize?
        if let badge = self.item.badge {
            var badgeImage: UIImage?
            if let currentBadge = self.currentBadge, currentBadge.badge == badge {
                badgeImage = currentBadge.image
            } else {
                switch badge.style {
                case .badge:
                    let badgeTextColor: UIColor = theme.badgeForegroundColor
                    let badgeString = NSAttributedString(string: badge.value, font: Font.regular(13.0), textColor: badgeTextColor)
                    let badgeTextBounds = badgeString.boundingRect(with: CGSize(width: 100.0, height: 100.0), options: [.usesLineFragmentOrigin], context: nil)

                    let badgeSideInset: CGFloat = 5.0
                    let badgeVerticalInset: CGFloat = 1.0
                    var badgeBackgroundSize = CGSize(width: badgeSideInset * 2.0 + ceil(badgeTextBounds.width), height: badgeVerticalInset * 2.0 + ceil(badgeTextBounds.height))
                    badgeBackgroundSize.width = max(badgeBackgroundSize.width, badgeBackgroundSize.height)
                    badgeImage = generateImage(badgeBackgroundSize, rotatedContext: { size, context in
                        context.clear(CGRect(origin: CGPoint(), size: size))
                        context.setFillColor(theme.badgeFillColor.cgColor)
                        context.addPath(UIBezierPath(roundedRect: CGRect(origin: CGPoint(), size: size), cornerRadius: size.height * 0.5).cgPath)
                        context.fillPath()

                        UIGraphicsPushContext(context)

                        badgeString.draw(at: CGPoint(x: badgeTextBounds.minX + floor((badgeBackgroundSize.width - badgeTextBounds.width) * 0.5), y: badgeTextBounds.minY + badgeVerticalInset))

                        UIGraphicsPopContext()
                    })
                case .label:
                    let badgeTextColor: UIColor = theme.badgeForegroundColor
                    let badgeString = NSAttributedString(string: badge.value, font: Font.semibold(11.0), textColor: badgeTextColor)
                    let badgeTextBounds = badgeString.boundingRect(with: CGSize(width: 100.0, height: 100.0), options: [.usesLineFragmentOrigin], context: nil)

                    let badgeSideInset: CGFloat = 3.0
                    let badgeVerticalInset: CGFloat = 1.0
                    let badgeBackgroundSize = CGSize(width: badgeSideInset * 2.0 + ceil(badgeTextBounds.width), height: badgeVerticalInset * 2.0 + ceil(badgeTextBounds.height))
                    badgeImage = generateImage(badgeBackgroundSize, rotatedContext: { size, context in
                        context.clear(CGRect(origin: CGPoint(), size: size))
                        context.setFillColor(theme.badgeFillColor.cgColor)
                        context.addPath(UIBezierPath(roundedRect: CGRect(origin: CGPoint(), size: size), cornerRadius: 5.0).cgPath)
                        context.fillPath()

                        UIGraphicsPushContext(context)

                        badgeString.draw(at: CGPoint(x: badgeTextBounds.minX + badgeSideInset + UIScreenPixel, y: badgeTextBounds.minY + badgeVerticalInset + UIScreenPixel))

                        UIGraphicsPopContext()
                    })
                }
            }

            let badgeIconNode: ASImageNode
            if let current = self.badgeIconNode {
                badgeIconNode = current
            } else {
                badgeIconNode = ASImageNode()
                self.badgeIconNode = badgeIconNode
                self.addSubnode(badgeIconNode)
            }
            badgeIconNode.image = badgeImage

            badgeSize = badgeImage?.size
        } else {
            if let badgeIconNode = self.badgeIconNode {
                self.badgeIconNode = nil
                badgeIconNode.removeFromSupernode()
            }
            badgeSize = nil
        }

        var checkSize: CGSize?
        if isSystemLayout, self.item.isChecked {
            let checkImage = contextMenuSystemCheckmarkImage(color: theme.primaryColor)
            self.checkNode.image = checkImage
            checkSize = checkImage?.size
        } else {
            self.checkNode.image = nil
        }
        self.checkNode.isHidden = checkSize == nil

        var maxTextWidth: CGFloat = constrainedSize.width
        maxTextWidth -= sideInset

        if isSystemLayout {
            maxTextWidth -= systemTitleX
        } else if let iconSize = iconSize {
            maxTextWidth -= max(standardIconWidth, iconSize.width)
            maxTextWidth -= iconSpacing
        } else {
            maxTextWidth -= sideInset
        }

        if let additionalIconSize {
            maxTextWidth -= additionalIconSize.width
        }

        if let badgeSize = badgeSize {
            maxTextWidth -= badgeSize.width
            maxTextWidth -= 8.0
        }

        maxTextWidth = max(1.0, maxTextWidth)

        let titleSize = self.titleLabelNode.updateLayout(CGSize(width: maxTextWidth, height: 1000.0))
        let subtitleSize = self.subtitleNode.updateLayout(CGSize(width: maxTextWidth, height: 1000.0))

        var minSize = CGSize()
        minSize.width += sideInset
        minSize.width += max(titleSize.width, subtitleSize.width)
        if isSystemLayout {
            minSize.width += systemTitleX
        } else if let iconSize = iconSize {
            minSize.width += max(standardIconWidth, iconSize.width)
            minSize.width += iconSideInset
            minSize.width += iconSpacing
        } else {
            minSize.width += sideInset
        }
        if let additionalIconSize {
            minSize.width += additionalIconSize.width
            minSize.width += iconSideInset
            minSize.width += iconSpacing
        }
        if let forcedHeight {
            minSize.height = forcedHeight
        } else {
            minSize.height += verticalInset * 2.0
            minSize.height += titleSize.height
            if subtitle != nil {
                minSize.height += titleSubtitleSpacing
                minSize.height += subtitleSize.height
            }
        }

        return (minSize: minSize, apply: { size, transition in
            var titleFrame = CGRect(origin: CGPoint(x: sideInset, y: verticalInset), size: titleSize)
            if let customTextInsets = self.item.customTextInsets {
                titleFrame.origin.x = customTextInsets.left
            }
            if let titleVerticalOffset {
                titleFrame = titleFrame.offsetBy(dx: 0.0, dy: titleVerticalOffset)
            }
            var subtitleFrame = CGRect(origin: CGPoint(x: titleFrame.minX, y: titleFrame.maxY + titleSubtitleSpacing), size: subtitleSize)
            if isSystemLayout {
                titleFrame.origin.x = systemTitleX
                subtitleFrame.origin.x = titleFrame.minX
            } else if iconSize != nil {
                titleFrame.origin.x = iconSideInset + 40.0
                subtitleFrame.origin.x = titleFrame.minX
            }

            if let checkSize {
                transition.updateFrame(node: self.checkNode, frame: CGRect(origin: CGPoint(x: floorToScreenPixels(systemCheckCenterX - checkSize.width * 0.5), y: floorToScreenPixels((size.height - checkSize.height) * 0.5) + UIScreenPixel), size: checkSize), beginWithCurrentState: true)
            }

            transition.updateFrameAdditive(node: self.titleLabelNode, frame: titleFrame)
            transition.updateFrameAdditive(node: self.subtitleNode, frame: subtitleFrame)

            if let badgeIconNode = self.badgeIconNode, let iconSize = badgeIconNode.image?.size {
                transition.updateFrame(node: badgeIconNode, frame: CGRect(origin: CGPoint(x: titleFrame.maxX + 8.0, y: titleFrame.minY + floor((titleFrame.height - iconSize.height) * 0.5)), size: iconSize))
            }

            if let iconSize {
                let iconY: CGFloat
                if isSystemLayout, let iconBaseline = self.iconNode.image?.baselineOffsetFromBottom {
                    // The system menu sits a symbol on the title's baseline, as text (measured: centering
                    // put `envelope.open` 2 px low and the squares 1 px high; the ink lands 1 px under the baseline).
                    iconY = floorToScreenPixels(titleFrame.minY + titleFont.ascender - (iconSize.height - iconBaseline)) + UIScreenPixel
                } else if case .secondLineWithAttributedValue = self.item.textLayout {
                    if self.item.iconSource != nil {
                        let textBlockFrame = titleFrame.union(subtitleFrame)
                        iconY = floor(textBlockFrame.midY - iconSize.height * 0.5)
                    } else {
                        iconY = titleFrame.minY + floor((titleFrame.height - iconSize.height) / 2.0)
                    }
                } else {
                    iconY = floor((size.height - iconSize.height) / 2.0)
                }
                let iconFrame = CGRect(
                    origin: CGPoint(
                        x: isSystemLayout ? floorToScreenPixels(systemIconCenterX - iconSize.width * 0.5) : iconSideInset + floor((standardIconWidth - iconSize.width) * 0.5),
                        y: iconY
                    ),
                    size: iconSize
                )
                transition.updateFrame(node: self.iconNode, frame: iconFrame, beginWithCurrentState: true)
            }

            if let additionalIconSize {
                let iconFrame = CGRect(
                    origin: CGPoint(
                        x: size.width - iconSideInset - additionalIconSize.width,
                        y: floor((size.height - additionalIconSize.height) / 2.0)
                    ),
                    size: additionalIconSize
                )
                transition.updateFrame(node: self.additionalIconNode, frame: iconFrame, beginWithCurrentState: true)
            }
        })
    }
}

/// The system menu's checkmark: `checkmark` at 15pt semibold, small scale (its ink, 31×30 px at 3x, matched the
/// SwiftUI `Menu`'s), rasterized so `ASImageNode` draws it at its own size.
private func contextMenuSystemCheckmarkImage(color: UIColor) -> UIImage? {
    guard let symbol = UIImage(systemName: "checkmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15.0, weight: .semibold, scale: .small))?.withTintColor(color, renderingMode: .alwaysOriginal) else {
        return nil
    }
    return UIGraphicsImageRenderer(size: symbol.size).image { _ in
        symbol.draw(at: CGPoint())
    }
}

private final class ContextControllerActionsListSeparatorItemNode: ASDisplayNode, ContextControllerActionsListItemNode {
    private let separatorView: UIImageView

    let needsPadding: Bool = false

    func canBeHighlighted() -> Bool {
        return false
    }

    func updateIsHighlighted(isHighlighted: Bool) {
    }

    func performAction() {
    }

    override init() {
        self.separatorView = UIImageView()
        self.separatorView.image = generateImage(CGSize(width: 1.0, height: 1.0), rotatedContext: { size, context in
            context.clear(CGRect(origin: CGPoint(), size: size))
            context.setFillColor(UIColor.white.cgColor)
            context.fill(CGRect(origin: CGPoint(x: 0.0, y: floorToScreenPixels((size.height - 1.0) * 0.5)), size: CGSize(width: size.width, height: 1.0)))
        })?.withRenderingMode(.alwaysTemplate)

        super.init()

        self.view.addSubview(self.separatorView)
    }

    func update(theme: ContextMenuTheme, constrainedSize: CGSize) -> (minSize: CGSize, apply: (_ size: CGSize, _ transition: ContainedViewLayoutTransition) -> Void) {
        // The system layout's separator (measured): a 21pt row, the line 30 px down, inset 24pt.
        let isSystemLayout = theme.itemLayout == .system
        return (minSize: CGSize(width: 0.0, height: isSystemLayout ? 21.0 : 20.0), apply: { size, transition in
            let sideInset: CGFloat = isSystemLayout ? 24.0 : 18.0
            let lineY: CGFloat = isSystemLayout ? 30.0 / 3.0 : floorToScreenPixels((size.height - 1.0) * 0.5)
            self.separatorView.tintColor = theme.itemSeparatorColor
            transition.updateFrame(view: self.separatorView, frame: CGRect(origin: CGPoint(x: sideInset, y: lineY), size: CGSize(width: max(0.0, size.width - sideInset * 2.0), height: 1.0)))
        })
    }
}

private final class ContextControllerActionsListCustomItemNode: ASDisplayNode, ContextControllerActionsListItemNode {
    func canBeHighlighted() -> Bool {
        if let itemNode = self.itemNode {
            return itemNode.canBeHighlighted()
        } else {
            return false
        }
    }

    func updateIsHighlighted(isHighlighted: Bool) {
        if let itemNode = self.itemNode {
            itemNode.updateIsHighlighted(isHighlighted: isHighlighted)
        }
    }

    func performAction() {
        if let itemNode = self.itemNode {
            itemNode.performAction()
        }
    }

    var needsPadding: Bool {
        if let itemNode = self.itemNode {
            return itemNode.needsPadding
        } else {
            return true
        }
    }

    private let getController: () -> ContextControllerProtocol?
    private let item: ContextMenuCustomItem
    private let requestDismiss: (ContextMenuActionResult) -> Void

    private var theme: ContextMenuTheme?
    private(set) var itemNode: ContextMenuCustomNode?

    init(
        getController: @escaping () -> ContextControllerProtocol?,
        item: ContextMenuCustomItem,
        requestDismiss: @escaping (ContextMenuActionResult) -> Void
    ) {
        self.getController = getController
        self.item = item
        self.requestDismiss = requestDismiss

        super.init()
    }

    func update(theme: ContextMenuTheme, constrainedSize: CGSize) -> (minSize: CGSize, apply: (_ size: CGSize, _ transition: ContainedViewLayoutTransition) -> Void) {
        if self.theme !== theme {
            if let itemNode = self.itemNode {
                itemNode.updateTheme(theme: theme)
            }
        }
        self.theme = theme

        let itemNode: ContextMenuCustomNode
        if let current = self.itemNode {
            itemNode = current
        } else {
            itemNode = self.item.node(
                theme: theme,
                getController: self.getController,
                actionSelected: { result in
                    switch result {
                    case .default, .dismissWithoutContent:
                        self.requestDismiss(result)
                    default:
                        break
                    }
                }
            )
            self.itemNode = itemNode
            self.addSubnode(itemNode)
        }

        let itemLayoutAndApply = itemNode.updateLayout(constrainedWidth: constrainedSize.width, constrainedHeight: constrainedSize.height)

        return (minSize: itemLayoutAndApply.0, apply: { size, transition in
            transition.updateFrame(node: itemNode, frame: CGRect(origin: CGPoint(), size: size), beginWithCurrentState: true)
            itemLayoutAndApply.1(size, transition)
        })
    }
}

public final class ContextControllerActionsListStackItem: ContextControllerActionsStackItem {
    final class Node: ASDisplayNode, ContextControllerActionsStackItemNode {
        private final class Params {
            let theme: ContextMenuTheme
            let constrainedSize: CGSize
            let standardMinWidth: CGFloat
            let standardMaxWidth: CGFloat
            let additionalBottomInset: CGFloat

            init(theme: ContextMenuTheme, constrainedSize: CGSize, standardMinWidth: CGFloat, standardMaxWidth: CGFloat, additionalBottomInset: CGFloat) {
                self.theme = theme
                self.constrainedSize = constrainedSize
                self.standardMinWidth = standardMinWidth
                self.standardMaxWidth = standardMaxWidth
                self.additionalBottomInset = additionalBottomInset
            }
        }

        private final class Item {
            let node: ContextControllerActionsListItemNode

            init(node: ContextControllerActionsListItemNode) {
                self.node = node
            }
        }

        private let requestUpdate: (ContainedViewLayoutTransition) -> Void
        private let getController: () -> ContextControllerProtocol?
        private let requestDismiss: (ContextMenuActionResult) -> Void
        private var items: [ContextMenuItem]
        private var itemNodes: [Item]

        private var hapticFeedback: HapticFeedback?

        private let highlightedItemBackgroundView: UIView
        private var highlightedItemNode: Item?

        private var params: Params?
        private var invalidatedItemNodes: Bool = false

        var wantsFullWidth: Bool {
            return false
        }

        init(
            getController: @escaping () -> ContextControllerProtocol?,
            requestDismiss: @escaping (ContextMenuActionResult) -> Void,
            requestUpdate: @escaping (ContainedViewLayoutTransition) -> Void,
            items: [ContextMenuItem]
        ) {
            self.requestUpdate = requestUpdate
            self.getController = getController
            self.requestDismiss = requestDismiss
            self.items = items

            var requestUpdateAction: ((AnyHashable, ContextMenuActionItem) -> Void)?
            self.itemNodes = items.map { item -> Item in
                switch item {
                case let .action(actionItem):
                    return Item(
                        node: ContextControllerActionsListActionItemNode(
                            getController: getController,
                            requestDismiss: requestDismiss,
                            requestUpdateAction: { id, action in
                                requestUpdateAction?(id, action)
                            },
                            item: actionItem
                        )
                    )
                case .separator:
                    return Item(
                        node: ContextControllerActionsListSeparatorItemNode()
                    )
                case let .custom(customItem, _):
                    return Item(
                        node: ContextControllerActionsListCustomItemNode(
                            getController: getController,
                            item: customItem,
                            requestDismiss: requestDismiss
                        )
                    )
                }
            }

            self.highlightedItemBackgroundView = UIView()
            self.highlightedItemBackgroundView.alpha = 0.0

            super.init()

            self.view.addSubview(self.highlightedItemBackgroundView)

            for item in self.itemNodes {
                self.addSubnode(item.node)
            }

            requestUpdateAction = { [weak self] id, action in
                guard let self else {
                    return
                }
                self.requestUpdateAction(id: id, action: action)
            }
        }

        func updateItems(items: [ContextMenuItem]) {
            self.items = items
            for i in 0 ..< items.count {
                if self.itemNodes.count < i {
                    break
                }
                if case let .action(action) = items[i] {
                    if let itemNode = self.itemNodes[i].node as? ContextControllerActionsListActionItemNode {
                        itemNode.setItem(item: action)
                    }
                }
            }
        }

        private func requestUpdateAction(id: AnyHashable, action: ContextMenuActionItem) {
            loop: for i in 0 ..< self.items.count {
                switch self.items[i] {
                case let .action(currentAction):
                    if currentAction.id == id {
                        let previousNode = self.itemNodes[i]
                        previousNode.node.removeFromSupernode()

                        let addedNode = Item(
                            node: ContextControllerActionsListActionItemNode(
                                getController: self.getController,
                                requestDismiss: self.requestDismiss,
                                requestUpdateAction: { [weak self] id, action in
                                    guard let self else {
                                        return
                                    }
                                    self.requestUpdateAction(id: id, action: action)
                                },
                                item: action
                            )
                        )
                        self.itemNodes[i] = addedNode
                        self.addSubnode(addedNode.node)

                        self.requestUpdate(.immediate)

                        break loop
                    }
                default:
                    break
                }
            }
        }

        private func update(transition: ContainedViewLayoutTransition) {
            if let params = self.params {
                let _ = self.update(
                    theme: params.theme,
                    constrainedSize: params.constrainedSize,
                    standardMinWidth: params.standardMinWidth,
                    standardMaxWidth: params.standardMaxWidth,
                    additionalBottomInset: params.additionalBottomInset,
                    transition: transition
                )
            }
        }

        func update(
            theme: ContextMenuTheme,
            constrainedSize: CGSize,
            standardMinWidth: CGFloat,
            standardMaxWidth: CGFloat,
            additionalBottomInset: CGFloat,
            transition: ContainedViewLayoutTransition
        ) -> (size: CGSize, apparentHeight: CGFloat) {
            self.params = Params(
                theme: theme,
                constrainedSize: constrainedSize,
                standardMinWidth: standardMinWidth,
                standardMaxWidth: standardMaxWidth,
                additionalBottomInset: additionalBottomInset
            )

            var highlightedItemFrame: CGRect?

            let verticalInset: CGFloat = 10.0

            var itemNodeLayouts: [(minSize: CGSize, apply: (_ size: CGSize, _ transition: ContainedViewLayoutTransition) -> Void)] = []
            var combinedSize = CGSize(width: 0.0, height: 0.0)
            for i in 0 ..< self.itemNodes.count {
                let item = self.itemNodes[i]

                let itemNodeLayout = item.node.update(
                    theme: theme,
                    constrainedSize: CGSize(width: standardMaxWidth, height: constrainedSize.height)
                )

                if item.node.needsPadding {
                    if i == 0 {
                        combinedSize.height += verticalInset
                    }
                }

                itemNodeLayouts.append(itemNodeLayout)
                combinedSize.width = max(combinedSize.width, itemNodeLayout.minSize.width)
                combinedSize.height += itemNodeLayout.minSize.height

                if item.node.needsPadding {
                    if i == self.itemNodes.count - 1 {
                        combinedSize.height += verticalInset
                    }
                }
            }
            self.invalidatedItemNodes = false
            combinedSize.width = max(combinedSize.width, standardMinWidth)

            var nextItemOrigin = CGPoint(x: 0.0, y: 0.0)
            for i in 0 ..< self.itemNodes.count {
                let item = self.itemNodes[i]
                let itemNodeLayout = itemNodeLayouts[i]

                var itemTransition = transition
                if item.node.frame.isEmpty {
                    itemTransition = .immediate
                }

                if item.node.needsPadding {
                    if i == 0 {
                        nextItemOrigin.y += verticalInset
                    }
                }

                let itemSize = CGSize(width: combinedSize.width, height: itemNodeLayout.minSize.height)
                let itemFrame = CGRect(origin: nextItemOrigin, size: itemSize)
                itemTransition.updateFrame(node: item.node, frame: itemFrame, beginWithCurrentState: true)

                itemNodeLayout.apply(itemSize, itemTransition)
                nextItemOrigin.y += itemSize.height

                if self.highlightedItemNode === item {
                    highlightedItemFrame = itemFrame
                }
            }

            if let highlightedItemFrame {
                self.highlightedItemBackgroundView.backgroundColor = theme.overallDarkAppearance ? UIColor.white : UIColor.black
                self.highlightedItemBackgroundView.setMonochromaticEffect(tintColor: self.highlightedItemBackgroundView.backgroundColor)

                var highlightTransition = ComponentTransition(transition)
                var animateIn = false
                if self.highlightedItemBackgroundView.alpha == 0.0 {
                    if self.highlightedItemBackgroundView.layer.animation(forKey: "opacity") == nil {
                        highlightTransition = .immediate
                    }
                    animateIn = true
                }
                let highlightFrame = CGRect(origin: CGPoint(x: 10.0, y: highlightedItemFrame.minY), size: CGSize(width: combinedSize.width - 10.0 * 2.0, height: highlightedItemFrame.height))
                highlightTransition.setFrame(view: self.highlightedItemBackgroundView, frame: highlightFrame)
                highlightTransition.setCornerRadius(layer: self.highlightedItemBackgroundView.layer, cornerRadius: min(20.0, highlightFrame.height * 0.5))
                if animateIn {
                    var alphaTransition = transition
                    if transition.isAnimated {
                        alphaTransition = .animated(duration: 0.2, curve: .easeInOut)
                    }
                    ComponentTransition(alphaTransition).setAlpha(view: self.highlightedItemBackgroundView, alpha: 0.1)
                }
            } else if self.highlightedItemBackgroundView.alpha != 0.0 {
                ComponentTransition(transition).setAlpha(view: self.highlightedItemBackgroundView, alpha: 0.0)
            }

            return (combinedSize, combinedSize.height)
        }

        func highlightGestureShouldBegin(location: CGPoint) -> Bool {
            for itemNode in self.itemNodes {
                if itemNode.node.frame.contains(location) {
                    if !itemNode.node.canBeHighlighted() {
                        return false
                    }
                    break
                }
            }
            return true
        }

        func highlightGestureMoved(location: CGPoint) {
            var highlightedItemNode: Item?
            for itemNode in self.itemNodes {
                if itemNode.node.frame.contains(location) {
                    if itemNode.node.canBeHighlighted() {
                        highlightedItemNode = itemNode
                    }
                    break
                }
            }
            if self.highlightedItemNode !== highlightedItemNode {
                self.highlightedItemNode?.node.updateIsHighlighted(isHighlighted: false)
                highlightedItemNode?.node.updateIsHighlighted(isHighlighted: true)

                self.highlightedItemNode = highlightedItemNode
                if self.hapticFeedback == nil {
                    self.hapticFeedback = HapticFeedback()
                }
                self.hapticFeedback?.tap()

                self.update(transition: .animated(duration: 0.16, curve: .easeInOut))
            }
        }

        func highlightGestureFinished(performAction: Bool) {
            if let highlightedItemNode = self.highlightedItemNode {
                self.highlightedItemNode = nil
                highlightedItemNode.node.updateIsHighlighted(isHighlighted: false)
                if performAction {
                    highlightedItemNode.node.performAction()
                }

                self.update(transition: .animated(duration: 0.2, curve: .easeInOut))
            }
        }

        func decreaseHighlightedIndex() {
            let previousHighlightedItemNode: Item? = self.highlightedItemNode
            if let highlightedItemNode = self.highlightedItemNode, let index = self.itemNodes.firstIndex(where: { $0 === highlightedItemNode }) {
                self.highlightedItemNode = self.itemNodes[max(0, index - 1)]
            } else {
                self.highlightedItemNode = self.itemNodes.first
            }

            if previousHighlightedItemNode !== self.highlightedItemNode {
                previousHighlightedItemNode?.node.updateIsHighlighted(isHighlighted: false)
                self.highlightedItemNode?.node.updateIsHighlighted(isHighlighted: true)
            }
        }

        func increaseHighlightedIndex() {
            let previousHighlightedItemNode: Item? = self.highlightedItemNode
            if let highlightedItemNode = self.highlightedItemNode, let index = self.itemNodes.firstIndex(where: { $0 === highlightedItemNode }) {
                self.highlightedItemNode = self.itemNodes[min(self.itemNodes.count - 1, index + 1)]
            } else {
                self.highlightedItemNode = self.itemNodes.first
            }

            if previousHighlightedItemNode !== self.highlightedItemNode {
                previousHighlightedItemNode?.node.updateIsHighlighted(isHighlighted: false)
                self.highlightedItemNode?.node.updateIsHighlighted(isHighlighted: true)
            }
        }
    }

    public let id: AnyHashable?
    public let items: [ContextMenuItem]
    public let dismissed: (() -> Void)?

    public init(
        id: AnyHashable?,
        items: [ContextMenuItem],
        dismissed: (() -> Void)?
    ) {
        self.id = id
        self.items = items
        self.dismissed = dismissed
    }

    public func node(
        getController: @escaping () -> ContextControllerProtocol?,
        requestDismiss: @escaping (ContextMenuActionResult) -> Void,
        requestUpdate: @escaping (ContainedViewLayoutTransition) -> Void,
        requestUpdateApparentHeight: @escaping (ContainedViewLayoutTransition) -> Void
    ) -> ContextControllerActionsStackItemNode {
        return Node(
            getController: getController,
            requestDismiss: requestDismiss,
            requestUpdate: requestUpdate,
            items: self.items
        )
    }
}

final class ContextControllerActionsCustomStackItem: ContextControllerActionsStackItem {
    private final class Node: ASDisplayNode, ContextControllerActionsStackItemNode {
        private let requestUpdate: (ContainedViewLayoutTransition) -> Void
        private let contentNode: ContextControllerItemsNode

        init(
            content: ContextControllerItemsContent,
            getController: @escaping () -> ContextControllerProtocol?,
            requestUpdate: @escaping (ContainedViewLayoutTransition) -> Void,
            requestUpdateApparentHeight: @escaping (ContainedViewLayoutTransition) -> Void
        ) {
            self.requestUpdate = requestUpdate
            self.contentNode = content.node(requestUpdate: { transition in
                requestUpdate(transition)
            }, requestUpdateApparentHeight: { transition in
                requestUpdateApparentHeight(transition)
            })

            super.init()

            self.addSubnode(self.contentNode)
        }

        var wantsFullWidth: Bool {
            return true
        }

        func update(
            theme: ContextMenuTheme,
            constrainedSize: CGSize,
            standardMinWidth: CGFloat,
            standardMaxWidth: CGFloat,
            additionalBottomInset: CGFloat,
            transition: ContainedViewLayoutTransition
        ) -> (size: CGSize, apparentHeight: CGFloat) {
            let contentLayout = self.contentNode.update(
                theme: theme,
                constrainedWidth: constrainedSize.width,
                maxHeight: constrainedSize.height,
                bottomInset: additionalBottomInset,
                transition: transition
            )
            transition.updateFrame(node: self.contentNode, frame: CGRect(origin: CGPoint(), size: contentLayout.cleanSize), beginWithCurrentState: true)

            return (contentLayout.cleanSize, contentLayout.apparentHeight)
        }

        func highlightGestureShouldBegin(location: CGPoint) -> Bool {
            return true
        }

        func highlightGestureMoved(location: CGPoint) {
        }

        func highlightGestureFinished(performAction: Bool) {
        }

        func decreaseHighlightedIndex() {
        }

        func increaseHighlightedIndex() {
        }
    }

    let id: AnyHashable?
    private let content: ContextControllerItemsContent
    let dismissed: (() -> Void)?

    init(
        id: AnyHashable?,
        content: ContextControllerItemsContent,
        dismissed: (() -> Void)?
    ) {
        self.id = id
        self.content = content
        self.dismissed = dismissed
    }

    func node(
        getController: @escaping () -> ContextControllerProtocol?,
        requestDismiss: @escaping (ContextMenuActionResult) -> Void,
        requestUpdate: @escaping (ContainedViewLayoutTransition) -> Void,
        requestUpdateApparentHeight: @escaping (ContainedViewLayoutTransition) -> Void
    ) -> ContextControllerActionsStackItemNode {
        return Node(
            content: self.content,
            getController: getController,
            requestUpdate: requestUpdate,
            requestUpdateApparentHeight: requestUpdateApparentHeight
        )
    }
}

func makeContextControllerActionsStackItem(items: ContextController.Items) -> [ContextControllerActionsStackItem] {
    switch items.content {
    case let .list(listItems):
        return [ContextControllerActionsListStackItem(id: items.id, items: listItems, dismissed: items.dismissed)]
    case let .twoLists(listItems1, listItems2):
        return [ContextControllerActionsListStackItem(id: items.id, items: listItems1, dismissed: items.dismissed), ContextControllerActionsListStackItem(id: nil, items: listItems2, dismissed: nil)]
    case let .custom(customContent):
        return [ContextControllerActionsCustomStackItem(id: items.id, content: customContent, dismissed: items.dismissed)]
    }
}

private final class ItemSelectionRecognizer: UIGestureRecognizer {
    var shouldBegin: ((CGPoint) -> Bool)?

    private var initialLocation: CGPoint?
    private var currentLocation: CGPoint?

    public override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)

        self.delaysTouchesBegan = false
        self.delaysTouchesEnded = false
    }

    public override func reset() {
        super.reset()

        self.initialLocation = nil
    }

    func cancel() {
        self.state = .failed
    }

    public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)

        if let location = touches.first?.location(in: self.view), let shouldBegin = self.shouldBegin, !shouldBegin(location) {
            self.state = .failed
            return
        }

        if self.initialLocation == nil {
            self.initialLocation = touches.first?.location(in: self.view)
        }
        self.currentLocation = self.initialLocation

        self.state = .began
    }

    public override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)

        self.state = .ended
    }

    public override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)

        self.state = .cancelled
    }

    public override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)

        self.currentLocation = touches.first?.location(in: self.view)

        self.state = .changed
    }

    public func translation(in: UIView?) -> CGPoint {
        if let initialLocation = self.initialLocation, let currentLocation = self.currentLocation {
            return CGPoint(x: currentLocation.x - initialLocation.x, y: currentLocation.y - initialLocation.y)
        }
        return CGPoint()
    }
}

public final class ContextControllerActionsStackNodeImpl: ASDisplayNode, ContextControllerActionsStackNode {
    public var usesClearGlass: Bool = false
    public var glassBlurRadius: CGFloat?
    /// Not in Telegram: `ContextController.Items.cornerRadius`.
    public var glassCornerRadius: CGFloat?
    /// Not in Telegram: `ContextController.Items.topCornerRadius`.
    public var glassTopCornerRadius: CGFloat?
    /// Not in Telegram: `ContextController.Items.foldsIntoSource`.
    public var foldsIntoSource: Bool = false

    final class NavigationContainer: ASDisplayNode, ASGestureRecognizerDelegate {
        let backgroundContainer: GlassBackgroundContainerView
        let contentContainer: LensTransitionContainer

        var requestUpdate: ((ContainedViewLayoutTransition) -> Void)?
        var requestPop: (() -> Void)?
        var transitionFraction: CGFloat = 0.0
        var cancelItemSelectionGesture: (() -> Void)?

        private var panRecognizer: InteractiveTransitionGestureRecognizer?

        var isNavigationEnabled: Bool = false {
            didSet {
                self.panRecognizer?.isEnabled = self.isNavigationEnabled
            }
        }

        override init() {
            self.backgroundContainer = GlassBackgroundContainerView(spacing: 28.0)
            self.contentContainer = LensTransitionContainer(frame: .zero)

            super.init()

            self.view.addSubview(self.backgroundContainer)
            self.backgroundContainer.contentView.addSubview(self.contentContainer)

            let panRecognizer = InteractiveTransitionGestureRecognizer(target: self, action: #selector(self.panGesture(_:)), allowedDirections: { [weak self] point in
                guard let strongSelf = self else {
                    return []
                }
                let _ = strongSelf
                return [.right]
            })
            panRecognizer.delegate = self.wrappedGestureRecognizerDelegate
            self.view.addGestureRecognizer(panRecognizer)
            self.panRecognizer = panRecognizer
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            if otherGestureRecognizer is ItemSelectionRecognizer {
                return true
            }
            return false
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            if let _ = otherGestureRecognizer as? InteractiveTransitionGestureRecognizer {
                return false
            }
            if let _ = otherGestureRecognizer as? UIPanGestureRecognizer {
                return true
            }
            return false
        }

        @objc private func panGesture(_ recognizer: UIPanGestureRecognizer) {
            switch recognizer.state {
            case .began:
                self.cancelItemSelectionGesture?()
                self.transitionFraction = 0.0
            case .changed:
                let distanceFactor: CGFloat = recognizer.translation(in: self.view).x / self.bounds.width
                let transitionFraction = max(0.0, min(1.0, distanceFactor))
                if self.transitionFraction != transitionFraction {
                    self.transitionFraction = transitionFraction
                    self.requestUpdate?(.immediate)
                }
            case .ended, .cancelled:
                let distanceFactor: CGFloat = recognizer.translation(in: self.view).x / self.bounds.width
                let transitionFraction = max(0.0, min(1.0, distanceFactor))
                if transitionFraction > 0.2 {
                    self.transitionFraction = 0.0
                    self.requestPop?()
                } else {
                    self.transitionFraction = 0.0
                    self.requestUpdate?(.animated(duration: 0.45, curve: .spring))
                }
            default:
                break
            }
        }

        func animateIn(from sourceView: UIView, sourceRect: CGRect, sourcePath: UIBezierPath?, alongsideAnimations: @escaping () -> Void) {
            self.contentContainer.animateIn(from: sourceView, sourceRect: sourceRect, sourcePath: sourcePath, alongsideAnimations: alongsideAnimations)
        }

        func animateOut(currentSource: (view: UIView, sourceRect: CGRect, sourcePath: UIBezierPath?)?, alongsideAnimations: @escaping () -> Void, completion: @escaping () -> Void) {
            self.contentContainer.animateOut(currentSource: currentSource, alongsideAnimations: alongsideAnimations, completion: completion)
        }

        func update(theme: ContextMenuTheme, presentation: Presentation, size: CGSize, usesClearGlass: Bool, glassBlurRadius: CGFloat?, cornerRadius: CGFloat?, topCornerRadius: CGFloat?, foldsIntoSource: Bool, transition: ContainedViewLayoutTransition) {
            let transition = ComponentTransition(transition)

            transition.setFrame(view: self.backgroundContainer, frame: CGRect(origin: CGPoint(), size: size))
            self.backgroundContainer.update(size: size, isDark: theme.overallDarkAppearance, transition: transition)

            transition.setPosition(view: self.contentContainer, position: CGRect(origin: CGPoint(), size: size).center)
            transition.setBounds(view: self.contentContainer, bounds: CGRect(origin: CGPoint(), size: size))
            self.backgroundContainer.nativeBlurRadius = glassBlurRadius
            self.contentContainer.nativeBlurRadius = glassBlurRadius
            self.contentContainer.topCornerRadius = topCornerRadius
            self.contentContainer.foldsIntoSource = foldsIntoSource
            self.contentContainer.update(size: size, cornerRadius: min(cornerRadius ?? 30.0, size.height * 0.5), isDark: theme.overallDarkAppearance, tintColor: GlassBackgroundView.TintColor(kind: usesClearGlass ? .custom(style: .clear, color: .clear) : .panel), transition: transition)
        }
    }

    final class ItemContainer: ASDisplayNode {
        let getController: () -> ContextControllerProtocol?
        let requestUpdate: (ContainedViewLayoutTransition) -> Void
        let item: ContextControllerActionsStackItem
        let node: ContextControllerActionsStackItemNode
        let dimNode: ASDisplayNode
        let itemDismissed: (() -> Void)?
        var storedScrollingState: CGFloat?
        let positionLock: CGFloat?

        init(
            getController: @escaping () -> ContextControllerProtocol?,
            requestDismiss: @escaping (ContextMenuActionResult) -> Void,
            requestUpdate: @escaping (ContainedViewLayoutTransition) -> Void,
            requestUpdateApparentHeight: @escaping (ContainedViewLayoutTransition) -> Void,
            item: ContextControllerActionsStackItem,
            itemDismissed: (() -> Void)?,
            positionLock: CGFloat?
        ) {
            self.getController = getController
            self.requestUpdate = requestUpdate
            self.item = item
            self.node = item.node(
                getController: getController,
                requestDismiss: requestDismiss,
                requestUpdate: requestUpdate,
                requestUpdateApparentHeight: requestUpdateApparentHeight
            )

            self.dimNode = ASDisplayNode()
            self.dimNode.isUserInteractionEnabled = false
            self.dimNode.alpha = 0.0

            self.itemDismissed = itemDismissed
            self.positionLock = positionLock

            super.init()

            self.clipsToBounds = true

            self.addSubnode(self.node)
            self.addSubnode(self.dimNode)
        }

        func update(
            theme: ContextMenuTheme,
            constrainedSize: CGSize,
            standardMinWidth: CGFloat,
            standardMaxWidth: CGFloat,
            additionalBottomInset: CGFloat,
            transitionFraction: CGFloat,
            transition: ContainedViewLayoutTransition
        ) -> (size: CGSize, apparentHeight: CGFloat) {
            let (size, apparentHeight) = self.node.update(
                theme: theme,
                constrainedSize: constrainedSize,
                standardMinWidth: standardMinWidth,
                standardMaxWidth: standardMaxWidth,
                additionalBottomInset: additionalBottomInset,
                transition: transition
            )

            let maxScaleOffset: CGFloat = 10.0
            let scaleOffset: CGFloat = 0.0 * transitionFraction + maxScaleOffset * (1.0 - transitionFraction)
            let scale: CGFloat = (size.width - scaleOffset) / size.width
            let yOffset: CGFloat = size.height * (1.0 - scale)
            let transitionOffset = (1.0 - transitionFraction) * size.width / 2.0
            transition.updatePosition(node: self.node, position: CGPoint(x: size.width / 2.0 + scaleOffset / 2.0 + transitionOffset, y: size.height / 2.0 - yOffset / 2.0), beginWithCurrentState: true)
            transition.updateBounds(node: self.node, bounds: CGRect(origin: CGPoint(), size: size), beginWithCurrentState: true)
            transition.updateTransformScale(node: self.node, scale: scale, beginWithCurrentState: true)

            return (size, apparentHeight)
        }

        func updateDimNode(theme: ContextMenuTheme, size: CGSize, transitionFraction: CGFloat, transition: ContainedViewLayoutTransition) {
            self.dimNode.backgroundColor = theme.sectionSeparatorColor

            transition.updateFrame(node: self.dimNode, frame: CGRect(origin: CGPoint(), size: size), beginWithCurrentState: true)
            transition.updateAlpha(node: self.dimNode, alpha: 1.0 - transitionFraction, beginWithCurrentState: true)
        }

        func highlightGestureShouldBegin(at location: CGPoint) -> Bool {
            return self.node.highlightGestureShouldBegin(location: self.view.convert(location, to: self.node.view))
        }

        func highlightGestureMoved(location: CGPoint) {
            self.node.highlightGestureMoved(location: self.view.convert(location, to: self.node.view))
        }

        func highlightGestureFinished(performAction: Bool) {
            self.node.highlightGestureFinished(performAction: performAction)
        }

        func decreaseHighlightedIndex() {
            self.node.decreaseHighlightedIndex()
        }

        func increaseHighlightedIndex() {
            self.node.increaseHighlightedIndex()
        }
    }

    private let getController: () -> ContextControllerProtocol?
    private let requestDismiss: (ContextMenuActionResult) -> Void
    private let requestUpdate: (ContainedViewLayoutTransition) -> Void

    private let navigationContainer: NavigationContainer
    private var itemContainers: [ItemContainer] = []
    private var dismissingItemContainers: [(container: ItemContainer, isPopped: Bool)] = []

    private var selectionPanGesture: ItemSelectionRecognizer?

    public var topPositionLock: CGFloat? {
        return self.itemContainers.last?.positionLock
    }

    public var storedScrollingState: CGFloat? {
        return self.itemContainers.last?.storedScrollingState
    }

    public init(
        getController: @escaping () -> ContextControllerProtocol?,
        requestDismiss: @escaping (ContextMenuActionResult) -> Void,
        requestUpdate: @escaping (ContainedViewLayoutTransition) -> Void
    ) {
        self.getController = getController
        self.requestDismiss = requestDismiss
        self.requestUpdate = requestUpdate

        self.navigationContainer = NavigationContainer()

        super.init()

        self.addSubnode(self.navigationContainer)

        self.navigationContainer.requestUpdate = { [weak self] transition in
            guard let strongSelf = self else {
                return
            }
            strongSelf.requestUpdate(transition)
        }

        self.navigationContainer.requestPop = { [weak self] in
            guard let strongSelf = self else {
                return
            }
            strongSelf.pop()
        }

        self.navigationContainer.cancelItemSelectionGesture = { [weak self] in
            self?.selectionPanGesture?.cancel()
        }

        let selectionPanGesture = ItemSelectionRecognizer(target: self, action: #selector(self.panGesture(_:)))
        selectionPanGesture.shouldBegin = { [weak self] point in
            guard let self, let topItemContainer = self.itemContainers.last else {
                return false
            }

            if topItemContainer.item is ContextControllerActionsCustomStackItem {
                return false
            }
            if !topItemContainer.highlightGestureShouldBegin(at: self.view.convert(point, to: topItemContainer.view)) {
                return false
            }

            return true
        }
        self.selectionPanGesture = selectionPanGesture
        self.view.addGestureRecognizer(selectionPanGesture)
        selectionPanGesture.isEnabled = false
    }

    override public func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let result = super.hitTest(point, with: event) else {
            return nil
        }
        return result
    }

    @objc private func panGesture(_ recognizer: UIPanGestureRecognizer) {
        switch recognizer.state {
        case .began, .changed:
            let location = recognizer.location(in: self.view)
            self.highlightGestureMoved(location: location)
        case .ended:
            self.highlightGestureFinished(performAction: true)
        case .cancelled:
            self.highlightGestureFinished(performAction: false)
        default:
            break
        }
    }

    public func replace(item: ContextControllerActionsStackItem, animated: Bool?) {
        if let item = item as? ContextControllerActionsListStackItem, let topContainer = self.itemContainers.first, let topItem = topContainer.item as? ContextControllerActionsListStackItem, let topId = topItem.id, let id = item.id, topId == id, item.items.count == topItem.items.count {
            if let topNode = topContainer.node as? ContextControllerActionsListStackItem.Node {
                var matches = true
                for i in 0 ..< item.items.count {
                    switch item.items[i] {
                    case .action:
                        if case .action = topItem.items[i] {
                        } else {
                            matches = false
                        }
                    case .custom:
                        if case .custom = topItem.items[i] {
                        } else {
                            matches = false
                        }
                    case .separator:
                        if case .separator = topItem.items[i] {
                        } else {
                            matches = false
                        }
                    }
                }

                if matches {
                    topNode.updateItems(items: item.items)
                    self.requestUpdate(.animated(duration: 0.3, curve: .spring))
                    return
                }
            }
        }

        var resolvedAnimated = false
        if let animated {
            resolvedAnimated = animated
        } else {
            if let id = item.id, let lastId = self.itemContainers.last?.item.id {
                if id != lastId {
                    resolvedAnimated = true
                }
            }
        }

        for itemContainer in self.itemContainers {
            if resolvedAnimated {
                self.dismissingItemContainers.append((itemContainer, false))
            } else {
                itemContainer.removeFromSupernode()
            }
        }
        self.itemContainers.removeAll()
        self.navigationContainer.isNavigationEnabled = self.itemContainers.count > 1

        self.push(item: item, currentScrollingState: nil, positionLock: nil, animated: resolvedAnimated)
    }

    public func push(item: ContextControllerActionsStackItem, currentScrollingState: CGFloat?, positionLock: CGFloat?, animated: Bool) {
        if let itemContainer = self.itemContainers.last {
            itemContainer.storedScrollingState = currentScrollingState
        }
        let itemContainer = ItemContainer(
            getController: self.getController,
            requestDismiss: self.requestDismiss,
            requestUpdate: self.requestUpdate,
            requestUpdateApparentHeight: { [weak self] transition in
                guard let strongSelf = self else {
                    return
                }
                strongSelf.requestUpdate(transition)
            },
            item: item,
            itemDismissed: item.dismissed,
            positionLock: positionLock
        )
        self.itemContainers.append(itemContainer)
        self.navigationContainer.contentContainer.contentsView.addSubview(itemContainer.view)
        self.navigationContainer.isNavigationEnabled = self.itemContainers.count > 1

        let transition: ContainedViewLayoutTransition
        if animated {
            transition = .animated(duration: self.itemContainers.count == 1 ? 0.3 : 0.45, curve: .spring)
        } else {
            transition = .immediate
        }
        self.requestUpdate(transition)
    }

    public func clearStoredScrollingState() {
        self.itemContainers.last?.storedScrollingState = nil
    }

    public func pop() {
        if self.itemContainers.count == 1 {
            //dismiss
        } else {
            let itemContainer = self.itemContainers[self.itemContainers.count - 1]
            self.itemContainers.remove(at: self.itemContainers.count - 1)
            self.dismissingItemContainers.append((itemContainer, true))

            itemContainer.itemDismissed?()
        }

        self.navigationContainer.isNavigationEnabled = self.itemContainers.count > 1

        let transition: ContainedViewLayoutTransition = .animated(duration: 0.45, curve: .spring)
        self.requestUpdate(transition)
    }

    public func update(
        theme: ContextMenuTheme,
        constrainedSize: CGSize,
        presentation: Presentation,
        transition: ContainedViewLayoutTransition
    ) -> CGSize {
        let animateAppearingContainers = transition.isAnimated && !self.dismissingItemContainers.isEmpty

        struct ItemLayout {
            var size: CGSize
            var apparentHeight: CGFloat
            var transitionFraction: CGFloat
            var alphaTransitionFraction: CGFloat
            var itemTransition: ContainedViewLayoutTransition
            var animateAppearingContainer: Bool
        }

        var topItemSize = CGSize()
        var itemLayouts: [ItemLayout] = []
        for i in 0 ..< self.itemContainers.count {
            let itemContainer = self.itemContainers[i]

            var animateAppearingContainer = false
            var itemContainerTransition = transition
            if itemContainer.bounds.isEmpty {
                itemContainerTransition = .immediate
                animateAppearingContainer = i == self.itemContainers.count - 1 && animateAppearingContainers || self.itemContainers.count > 1
            }

            let itemConstrainedHeight: CGFloat = constrainedSize.height

            let transitionFraction: CGFloat
            let alphaTransitionFraction: CGFloat
            if i == self.itemContainers.count - 1 {
                transitionFraction = self.navigationContainer.transitionFraction
                alphaTransitionFraction = 1.0
            } else if i == self.itemContainers.count - 2 {
                transitionFraction = self.navigationContainer.transitionFraction - 1.0
                alphaTransitionFraction = self.navigationContainer.transitionFraction
            } else {
                transitionFraction = 0.0
                alphaTransitionFraction = 0.0
            }

            let itemContainerConstrainedSize: CGSize
            let standardMinWidth: CGFloat
            let standardMaxWidth: CGFloat
            let additionalBottomInset: CGFloat

            if itemContainer.node.wantsFullWidth {
                itemContainerConstrainedSize = CGSize(width: constrainedSize.width, height: itemConstrainedHeight)
                standardMaxWidth = 240.0
                standardMinWidth = standardMaxWidth
                additionalBottomInset = 0.0
            } else {
                itemContainerConstrainedSize = CGSize(width: constrainedSize.width, height: itemConstrainedHeight)
                // The system menu is at least 250pt wide (measured); Telegram's 220…240.
                standardMinWidth = theme.itemLayout == .system ? 250.0 : 220.0
                standardMaxWidth = theme.itemLayout == .system ? 280.0 : 240.0
                additionalBottomInset = 0.0
            }

            let itemSize = itemContainer.update(
                theme: theme,
                constrainedSize: itemContainerConstrainedSize,
                standardMinWidth: standardMinWidth,
                standardMaxWidth: standardMaxWidth,
                additionalBottomInset: additionalBottomInset,
                transitionFraction: alphaTransitionFraction,
                transition: itemContainerTransition
            )
            if i == self.itemContainers.count - 1 {
                topItemSize = itemSize.size
            }

            itemLayouts.append(ItemLayout(
                size: itemSize.size,
                apparentHeight: itemSize.apparentHeight,
                transitionFraction: transitionFraction,
                alphaTransitionFraction: alphaTransitionFraction,
                itemTransition: itemContainerTransition,
                animateAppearingContainer: animateAppearingContainer
            ))
        }

        let topItemApparentHeight: CGFloat
        let topItemWidth: CGFloat
        if itemLayouts.isEmpty {
            topItemApparentHeight = 0.0
            topItemWidth = 0.0
        } else if itemLayouts.count == 1 {
            topItemApparentHeight = itemLayouts[0].apparentHeight
            topItemWidth = itemLayouts[0].size.width
        } else {
            let lastItemLayout = itemLayouts[itemLayouts.count - 1]
            let previousItemLayout = itemLayouts[itemLayouts.count - 2]
            let transitionFraction = self.navigationContainer.transitionFraction

            topItemApparentHeight = lastItemLayout.apparentHeight * (1.0 - transitionFraction) + previousItemLayout.apparentHeight * transitionFraction
            topItemWidth = lastItemLayout.size.width * (1.0 - transitionFraction) + previousItemLayout.size.width * transitionFraction
        }

        let navigationContainerFrame: CGRect
        if topItemApparentHeight > 0.0 {
            navigationContainerFrame = CGRect(origin: CGPoint(), size: CGSize(width: topItemWidth, height: max(14 * 2.0, topItemApparentHeight)))
        } else {
            navigationContainerFrame = .zero
        }
        transition.updateFrame(node: self.navigationContainer, frame: navigationContainerFrame, beginWithCurrentState: true)
        if !navigationContainerFrame.isEmpty {
            self.navigationContainer.update(theme: theme, presentation: presentation, size: navigationContainerFrame.size, usesClearGlass: self.usesClearGlass, glassBlurRadius: self.glassBlurRadius, cornerRadius: self.glassCornerRadius, topCornerRadius: self.glassTopCornerRadius, foldsIntoSource: self.foldsIntoSource, transition: transition)
        }

        for i in 0 ..< self.itemContainers.count {
            let xOffset: CGFloat
            if itemLayouts[i].transitionFraction < 0.0 {
                xOffset = itemLayouts[i].transitionFraction * itemLayouts[i].size.width
            } else {
                if i != 0 {
                    xOffset = itemLayouts[i].transitionFraction * itemLayouts[i - 1].size.width
                } else {
                    xOffset = itemLayouts[i].transitionFraction * topItemWidth
                }
            }
            let itemFrame = CGRect(origin: CGPoint(x: xOffset, y: 0.0), size: CGSize(width: itemLayouts[i].size.width, height: navigationContainerFrame.height))

            itemLayouts[i].itemTransition.updateFrame(node: self.itemContainers[i], frame: itemFrame, beginWithCurrentState: true)
            if itemLayouts[i].animateAppearingContainer {
                transition.animatePositionAdditive(node: self.itemContainers[i], offset: CGPoint(x: itemFrame.width, y: 0.0))
            }

            self.itemContainers[i].updateDimNode(theme: theme, size: CGSize(width: itemLayouts[i].size.width, height: navigationContainerFrame.size.height), transitionFraction: itemLayouts[i].alphaTransitionFraction, transition: transition)
        }

        for (itemContainer, isPopped) in self.dismissingItemContainers {
            var position = itemContainer.position
            if isPopped {
                position.x = itemContainer.bounds.width / 2.0 + topItemWidth
            } else {
                position.x = itemContainer.bounds.width / 2.0 - topItemWidth
            }
            transition.updatePosition(node: itemContainer, position: position, completion: { [weak itemContainer] _ in
                itemContainer?.removeFromSupernode()
            })
        }
        self.dismissingItemContainers.removeAll()

        return CGSize(width: topItemWidth, height: topItemSize.height)
    }

    public func highlightGestureMoved(location: CGPoint) {
        if let topItemContainer = self.itemContainers.last {
            topItemContainer.highlightGestureMoved(location: self.view.convert(location, to: topItemContainer.view))
        }
    }

    public func highlightGestureFinished(performAction: Bool) {
        if let topItemContainer = self.itemContainers.last {
            topItemContainer.highlightGestureFinished(performAction: performAction)
        }
    }

    public func decreaseHighlightedIndex() {
        if let topItemContainer = self.itemContainers.last {
            topItemContainer.decreaseHighlightedIndex()
        }
    }

    public func increaseHighlightedIndex() {
        if let topItemContainer = self.itemContainers.last {
            topItemContainer.increaseHighlightedIndex()
        }
    }

    public func updatePanSelection(isEnabled: Bool) {
        if let selectionPanGesture = self.selectionPanGesture {
            selectionPanGesture.isEnabled = isEnabled
        }
    }

    public func animateIn() {
    }

    static var supportsLiquidMorph: Bool {
        return LensTransitionContainer.isMorphSupported
    }

    func animateIn(from sourceView: UIView, sourceRect: CGRect, sourcePath: UIBezierPath?, alongsideAnimations: @escaping () -> Void) {
        let accessories = self.subnodes?.filter { $0 !== self.navigationContainer } ?? []
        for node in accessories {
            node.alpha = 0.0
        }
        self.navigationContainer.animateIn(from: sourceView, sourceRect: sourceRect, sourcePath: sourcePath, alongsideAnimations: {
            for node in accessories {
                node.alpha = 1.0
            }
            alongsideAnimations()
        })
    }

    /// `currentSource` is the morph source's outline resolved for this close, as `animateIn` was given it at opening.
    func animateOut(currentSource: (view: UIView, sourceRect: CGRect, sourcePath: UIBezierPath?)?, alongsideAnimations: @escaping () -> Void, completion: @escaping () -> Void) {
        let accessories = self.subnodes?.filter { $0 !== self.navigationContainer } ?? []
        self.navigationContainer.animateOut(currentSource: currentSource, alongsideAnimations: {
            for node in accessories {
                node.alpha = 0.0
            }
            alongsideAnimations()
        }, completion: completion)
    }
}
