// Ported from Telegram-iOS submodules/ContextUI/Sources/ContextController.swift (commit in VENDORED): the public
// types of the context menu, reduced to the menu opened from a reference view (`ContextContentSource.reference`).
//
// Stripped: the location/extracted/controller content sources and everything they take (`ContextControllerTake-
// ViewInfo`, `ContextExtractedContentSource`, …), reactions, tips, peek/pinch, entities and animated emoji in
// titles, icon/Lottie animations, `AccountContext`/`TelegramCore`, keyboard shortcuts, and the `make…Impl`
// indirections that only break Telegram's module cycle (ContextUI ↔ ContextControllerImpl are one module here).
// `PresentationData`/`PresentationTheme` became `ContextMenuTheme`; `ContextController` stays a protocol with
// Telegram's typealiases, implemented by `ContextControllerImpl`, which is not a Display `ViewController` (the app
// has no `WindowHost`): it presents its node itself (see ContextControllerImpl.swift).
import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit

public protocol ContextControllerProtocol: AnyObject {
    var useComplexItemsTransitionAnimation: Bool { get set }
    var immediateItemsTransitionAnimation: Bool { get set }

    func dismiss(completion: (() -> Void)?)
    func dismiss(result: ContextMenuActionResult, completion: (() -> Void)?)

    func getActionsMinHeight() -> ContextController.ActionsHeight?
    func setItems(_ items: Signal<ContextController.Items, NoError>, minHeight: ContextController.ActionsHeight?, animated: Bool)
    func pushItems(items: Signal<ContextController.Items, NoError>)
    func popItems()
}

public enum ContextMenuActionItemTextLayout {
    case singleLine
    case twoLinesMax
    case secondLineWithValue(String)
    case secondLineWithAttributedValue(NSAttributedString)
    case multiline
}

public enum ContextMenuActionItemTextColor {
    case primary
    case destructive
    case disabled
}

public enum ContextMenuActionResult {
    case `default`
    case dismissWithoutContent

    case custom(ContainedViewLayoutTransition)
}

public enum ContextMenuActionItemFont {
    case regular
    case small
    case custom(font: UIFont, height: CGFloat?, verticalOffset: CGFloat?)
}

public struct ContextMenuActionItemIconSource {
    public let size: CGSize
    public let contentMode: UIView.ContentMode
    public let cornerRadius: CGFloat
    public let signal: Signal<UIImage?, NoError>

    public init(size: CGSize, contentMode: UIView.ContentMode = .scaleToFill, cornerRadius: CGFloat = 0.0, signal: Signal<UIImage?, NoError>) {
        self.size = size
        self.contentMode = contentMode
        self.cornerRadius = cornerRadius
        self.signal = signal
    }
}

public enum ContextMenuActionItemIconPosition {
    case left
    case right
}

public enum ContextMenuActionBadgeColor {
    case accent
    case inactive
}

public struct ContextMenuActionBadge: Equatable {
    public enum Style {
        case badge
        case label
    }

    public var value: String
    public var color: ContextMenuActionBadgeColor
    public var style: Style

    public init(value: String, color: ContextMenuActionBadgeColor, style: Style = .badge) {
        self.value = value
        self.color = color
        self.style = style
    }
}

public final class ContextMenuActionItem {
    public final class Action {
        public let controller: ContextControllerProtocol?
        public let dismissWithResult: (ContextMenuActionResult) -> Void
        public let updateAction: (AnyHashable, ContextMenuActionItem) -> Void

        public init(controller: ContextControllerProtocol?, dismissWithResult: @escaping (ContextMenuActionResult) -> Void, updateAction: @escaping (AnyHashable, ContextMenuActionItem) -> Void) {
            self.controller = controller
            self.dismissWithResult = dismissWithResult
            self.updateAction = updateAction
        }
    }

    public let id: AnyHashable?
    public let text: String
    public let textColor: ContextMenuActionItemTextColor
    public let textFont: ContextMenuActionItemFont
    public let textLayout: ContextMenuActionItemTextLayout
    public let customTextInsets: UIEdgeInsets?
    public let parseMarkdown: Bool
    public let badge: ContextMenuActionBadge?
    /// Not in Telegram: draws the system menu's leading checkmark (`ContextMenuTheme.ItemLayout.system` only).
    public let isChecked: Bool
    public let icon: (ContextMenuTheme) -> UIImage?
    /// Drawn at the row's trailing edge (Telegram's name, kept so the code diffs).
    public let additionalLeftIcon: ((ContextMenuTheme) -> UIImage?)?
    public let iconSource: ContextMenuActionItemIconSource?
    public let iconPosition: ContextMenuActionItemIconPosition
    public let textIcon: (ContextMenuTheme) -> UIImage?
    public let textLinkAction: () -> Void
    public let action: ((Action) -> Void)?
    public let longPressAction: ((Action) -> Void)?

    convenience public init(
        id: AnyHashable? = nil,
        text: String,
        textColor: ContextMenuActionItemTextColor = .primary,
        textLayout: ContextMenuActionItemTextLayout = .twoLinesMax,
        customTextInsets: UIEdgeInsets? = nil,
        textFont: ContextMenuActionItemFont = .regular,
        parseMarkdown: Bool = false,
        badge: ContextMenuActionBadge? = nil,
        isChecked: Bool = false,
        icon: @escaping (ContextMenuTheme) -> UIImage?,
        additionalLeftIcon: ((ContextMenuTheme) -> UIImage?)? = nil,
        iconSource: ContextMenuActionItemIconSource? = nil,
        iconPosition: ContextMenuActionItemIconPosition = .right,
        textIcon: @escaping (ContextMenuTheme) -> UIImage? = { _ in return nil },
        textLinkAction: @escaping () -> Void = {},
        action: ((ContextControllerProtocol?, @escaping (ContextMenuActionResult) -> Void) -> Void)?,
        longPressAction: ((ContextControllerProtocol?, @escaping (ContextMenuActionResult) -> Void) -> Void)? = nil
    ) {
        self.init(
            id: id,
            text: text,
            textColor: textColor,
            textLayout: textLayout,
            customTextInsets: customTextInsets,
            textFont: textFont,
            parseMarkdown: parseMarkdown,
            badge: badge,
            isChecked: isChecked,
            icon: icon,
            additionalLeftIcon: additionalLeftIcon,
            iconSource: iconSource,
            iconPosition: iconPosition,
            textIcon: textIcon,
            textLinkAction: textLinkAction,
            action: action.flatMap { action in
                return { impl in
                    action(impl.controller, impl.dismissWithResult)
                }
            },
            longPressAction: longPressAction.flatMap { longPressAction in
                return { impl in
                    longPressAction(impl.controller, impl.dismissWithResult)
                }
            }
        )
    }

    public init(
        id: AnyHashable? = nil,
        text: String,
        textColor: ContextMenuActionItemTextColor = .primary,
        textLayout: ContextMenuActionItemTextLayout = .twoLinesMax,
        customTextInsets: UIEdgeInsets? = nil,
        textFont: ContextMenuActionItemFont = .regular,
        parseMarkdown: Bool = false,
        badge: ContextMenuActionBadge? = nil,
        isChecked: Bool = false,
        icon: @escaping (ContextMenuTheme) -> UIImage?,
        additionalLeftIcon: ((ContextMenuTheme) -> UIImage?)? = nil,
        iconSource: ContextMenuActionItemIconSource? = nil,
        iconPosition: ContextMenuActionItemIconPosition = .right,
        textIcon: @escaping (ContextMenuTheme) -> UIImage? = { _ in return nil },
        textLinkAction: @escaping () -> Void = {},
        action: ((Action) -> Void)?,
        longPressAction: ((Action) -> Void)? = nil
    ) {
        self.id = id
        self.text = text
        self.textColor = textColor
        self.textFont = textFont
        self.textLayout = textLayout
        self.customTextInsets = customTextInsets
        self.parseMarkdown = parseMarkdown
        self.badge = badge
        self.isChecked = isChecked
        self.icon = icon
        self.additionalLeftIcon = additionalLeftIcon
        self.iconSource = iconSource
        self.iconPosition = iconPosition
        self.textIcon = textIcon
        self.textLinkAction = textLinkAction
        self.action = action
        self.longPressAction = longPressAction
    }
}

public protocol ContextMenuCustomNode: ASDisplayNode {
    func updateLayout(constrainedWidth: CGFloat, constrainedHeight: CGFloat) -> (CGSize, (CGSize, ContainedViewLayoutTransition) -> Void)
    func updateTheme(theme: ContextMenuTheme)

    func canBeHighlighted() -> Bool
    func updateIsHighlighted(isHighlighted: Bool)
    func performAction()

    var needsSeparator: Bool { get }
    var needsPadding: Bool { get }
}

public extension ContextMenuCustomNode {
    var needsSeparator: Bool {
        return true
    }

    var needsPadding: Bool {
        return true
    }
}

public protocol ContextMenuCustomItem {
    func node(theme: ContextMenuTheme, getController: @escaping () -> ContextControllerProtocol?, actionSelected: @escaping (ContextMenuActionResult) -> Void) -> ContextMenuCustomNode
}

public enum ContextMenuItem {
    case action(ContextMenuActionItem)
    case custom(ContextMenuCustomItem, Bool)
    case separator
}

public final class ContextControllerReferenceViewInfo {
    public enum ActionsPosition {
        case bottom
        case top
    }
    /// Optional visible shape in referenceView bounds coordinates.
    public let sourcePath: UIBezierPath?
    public let referenceView: UIView
    public let contentAreaInScreenSpace: CGRect
    public let insets: UIEdgeInsets
    public let customPosition: CGPoint?
    public let actionsPosition: ActionsPosition
    public let centersMorphedActions: Bool

    public init(referenceView: UIView, contentAreaInScreenSpace: CGRect, insets: UIEdgeInsets = UIEdgeInsets(), customPosition: CGPoint? = nil, actionsPosition: ActionsPosition = .bottom, sourcePath: UIBezierPath? = nil, centersMorphedActions: Bool = false) {
        self.sourcePath = sourcePath
        self.centersMorphedActions = centersMorphedActions
        self.referenceView = referenceView
        self.contentAreaInScreenSpace = contentAreaInScreenSpace
        self.insets = insets
        self.customPosition = customPosition
        self.actionsPosition = actionsPosition
    }
}

public protocol ContextReferenceContentSource: AnyObject {
    var keepInPlace: Bool { get }
    var shouldBeDismissed: Signal<Bool, NoError> { get }
    var forceDisplayBelowKeyboard: Bool { get }

    func transitionInfo() -> ContextControllerReferenceViewInfo?
}

public extension ContextReferenceContentSource {
    var keepInPlace: Bool {
        return false
    }

    var forceDisplayBelowKeyboard: Bool {
        return false
    }

    var shouldBeDismissed: Signal<Bool, NoError> {
        return .single(false)
    }
}

public enum ContextContentSource {
    case reference(ContextReferenceContentSource)
}

public protocol ContextControllerItemsNode: ASDisplayNode {
    func update(theme: ContextMenuTheme, constrainedWidth: CGFloat, maxHeight: CGFloat, bottomInset: CGFloat, transition: ContainedViewLayoutTransition) -> (cleanSize: CGSize, apparentHeight: CGFloat)

    var apparentHeight: CGFloat { get }
}

/// Content of a menu page that isn't a list of items (`ContextController.Items.Content.custom`): its node lays itself
/// out in `update` and returns its size, and asks the menu for a new layout through `requestUpdate` whenever that
/// size changes (the stack animates the glass to it with the transition it passes).
public protocol ContextControllerItemsContent: AnyObject {
    func node(
        requestUpdate: @escaping (ContainedViewLayoutTransition) -> Void,
        requestUpdateApparentHeight: @escaping (ContainedViewLayoutTransition) -> Void
    ) -> ContextControllerItemsNode
}

public final class ContextControllerSource {
    public let id: AnyHashable
    public let title: String
    public let source: ContextContentSource
    public let items: Signal<ContextController.Items, NoError>

    public init(
        id: AnyHashable,
        title: String,
        source: ContextContentSource,
        items: Signal<ContextController.Items, NoError>
    ) {
        self.id = id
        self.title = title
        self.source = source
        self.items = items
    }
}

public final class ContextControllerConfiguration {
    public let sources: [ContextControllerSource]
    public let initialId: AnyHashable

    public init(sources: [ContextControllerSource], initialId: AnyHashable) {
        self.sources = sources
        self.initialId = initialId
    }
}

public struct ContextControllerItems {
    public enum Content {
        case list([ContextMenuItem])
        case twoLists([ContextMenuItem], [ContextMenuItem])
        case custom(ContextControllerItemsContent)
    }

    public var id: AnyHashable?
    public var content: Content
    public var disablePositionLock: Bool
    public var dismissed: (() -> Void)?
    public var usesClearGlass: Bool
    public var glassBlurRadius: CGFloat?
    /// Not in Telegram: the menu's least distance from the screen's sides (Telegram's 16pt when nil).
    public var screenEdgeInset: CGFloat?
    /// Not in Telegram: the glass's corner radius (Telegram's 30pt when nil), at most half the menu's height.
    public var cornerRadius: CGFloat?
    /// Not in Telegram: the top corners' radius, when it differs from `cornerRadius` (`LensTransitionContainer`
    /// explains how it goes with the morph).
    public var topCornerRadius: CGFloat?
    /// Not in Telegram: how far past the source's top edge a morphing menu starts (0 when nil: on the source's top).
    public var sourceOverhang: CGFloat?
    /// Not in Telegram: a morphing menu closes by folding its own glass into the source's instead of through UIKit's
    /// morph (`LensTransitionContainer.foldsIntoSource`).
    public var foldsIntoSource: Bool

    public init(
        id: AnyHashable? = nil,
        content: Content,
        disablePositionLock: Bool = false,
        dismissed: (() -> Void)? = nil,
        usesClearGlass: Bool = false,
        glassBlurRadius: CGFloat? = nil,
        screenEdgeInset: CGFloat? = nil,
        cornerRadius: CGFloat? = nil,
        topCornerRadius: CGFloat? = nil,
        sourceOverhang: CGFloat? = nil,
        foldsIntoSource: Bool = false
    ) {
        self.foldsIntoSource = foldsIntoSource
        self.topCornerRadius = topCornerRadius
        self.sourceOverhang = sourceOverhang
        self.usesClearGlass = usesClearGlass
        self.glassBlurRadius = glassBlurRadius
        self.screenEdgeInset = screenEdgeInset
        self.cornerRadius = cornerRadius
        self.id = id
        self.content = content
        self.disablePositionLock = disablePositionLock
        self.dismissed = dismissed
    }

    public init() {
        self.id = nil
        self.content = .list([])
        self.disablePositionLock = false
        self.dismissed = nil
        self.usesClearGlass = false
        self.glassBlurRadius = nil
        self.screenEdgeInset = nil
        self.cornerRadius = nil
        self.sourceOverhang = nil
        self.topCornerRadius = nil
        self.foldsIntoSource = false
    }
}

public enum ContextControllerPreviousActionsTransition {
    case scale
    case slide(forward: Bool)
}

public final class ContextControllerActionsHeight {
    public let minY: CGFloat
    public let contentOffset: CGFloat

    public init(minY: CGFloat, contentOffset: CGFloat) {
        self.minY = minY
        self.contentOffset = contentOffset
    }
}

public protocol ContextController: ContextControllerProtocol {
    typealias ContentSource = ContextContentSource
    typealias ItemsNode = ContextControllerItemsNode
    typealias ItemsContent = ContextControllerItemsContent
    typealias Source = ContextControllerSource
    typealias Configuration = ContextControllerConfiguration
    typealias Items = ContextControllerItems
    typealias PreviousActionsTransition = ContextControllerPreviousActionsTransition
    typealias ActionsHeight = ContextControllerActionsHeight

    var dismissed: (() -> Void)? { get set }
    var dismissedForCancel: (() -> Void)? { get set }
    var passthroughHitTest: ((CGPoint) -> UIView?)? { get set }

    func updateTheme(theme: ContextMenuTheme)
    func dismissWithCustomTransition(transition: ContainedViewLayoutTransition, completion: (() -> Void)?)
    func dismissWithoutContent()
    func dismissNow()
}

public func makeContextController(
    theme: ContextMenuTheme,
    source: ContextContentSource,
    items: Signal<ContextController.Items, NoError>
) -> ContextControllerImpl {
    return ContextControllerImpl(
        theme: theme,
        configuration: ContextController.Configuration(
            sources: [ContextController.Source(
                id: AnyHashable(0 as Int),
                title: "",
                source: source,
                items: items
            )],
            initialId: AnyHashable(0 as Int)
        )
    )
}

public enum ContextControllerActionsStackNodePresentation {
    case modal
    case inline
    case additional
}

public protocol ContextControllerActionsStackItemNode: ASDisplayNode {
    var wantsFullWidth: Bool { get }

    func update(
        theme: ContextMenuTheme,
        constrainedSize: CGSize,
        standardMinWidth: CGFloat,
        standardMaxWidth: CGFloat,
        additionalBottomInset: CGFloat,
        transition: ContainedViewLayoutTransition
    ) -> (size: CGSize, apparentHeight: CGFloat)

    func highlightGestureShouldBegin(location: CGPoint) -> Bool
    func highlightGestureMoved(location: CGPoint)
    func highlightGestureFinished(performAction: Bool)

    func decreaseHighlightedIndex()
    func increaseHighlightedIndex()
}

public protocol ContextControllerActionsStackItem: AnyObject {
    func node(
        getController: @escaping () -> ContextControllerProtocol?,
        requestDismiss: @escaping (ContextMenuActionResult) -> Void,
        requestUpdate: @escaping (ContainedViewLayoutTransition) -> Void,
        requestUpdateApparentHeight: @escaping (ContainedViewLayoutTransition) -> Void
    ) -> ContextControllerActionsStackItemNode

    var id: AnyHashable? { get }
    var dismissed: (() -> Void)? { get }
}

public protocol ContextControllerActionsStackNode: ASDisplayNode {
    typealias Presentation = ContextControllerActionsStackNodePresentation

    var topPositionLock: CGFloat? { get }
    var storedScrollingState: CGFloat? { get }

    func replace(item: ContextControllerActionsStackItem, animated: Bool?)
    func push(item: ContextControllerActionsStackItem, currentScrollingState: CGFloat?, positionLock: CGFloat?, animated: Bool)
    func clearStoredScrollingState()
    func pop()
    func update(
        theme: ContextMenuTheme,
        constrainedSize: CGSize,
        presentation: Presentation,
        transition: ContainedViewLayoutTransition
    ) -> CGSize
    func highlightGestureMoved(location: CGPoint)
    func highlightGestureFinished(performAction: Bool)
    func decreaseHighlightedIndex()
    func increaseHighlightedIndex()
    func updatePanSelection(isEnabled: Bool)
    func animateIn()
}
