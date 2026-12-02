// Ported from Telegram-iOS submodules/TelegramUI/Components/ContextControllerImpl/Sources/
// ContextControllerExtractedPresentationNode.swift (commit in VENDORED), reduced to the `.reference` source: the
// menu placed against a reference view and, when that view opts in (`morphsIntoContextMenu`), morphing out of it.
//
// Kept as upstream: the hidden `scroller` whose pan recognizer drives `scrollNode` (its bounds rewritten in
// `scrollViewDidScroll` per `overscrollMode`: unrestricted, top only with the 0.35 rubber band, or disabled), the
// dismiss tap, the main and additional action stacks, the reference placement (below or above the source, left-
// aligned or centered, clamped 16pt from the screen edges; a morphing menu takes the source's place, sharing its
// top edge and its side nearest the screen edge), the morph in/out through the stack's `LensTransitionContainer`
// and, without it, the 0.42 s spring scale-in / 0.2 s scale-out.
// Changed: the scroller's pan is disabled while the menu fits on screen (see `update`), so it can't cancel the
// touches of controls in a custom page.
// Stripped: the location/extracted/controller sources (`ItemContentNode`, `ControllerContentNode`, portal
// staging, content retargeting while animating out), reactions and reaction previews, undo toasts, overlay views.
import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit

final class ContextControllerExtractedPresentationNode: ASDisplayNode, ContextControllerPresentationNode, ASScrollViewDelegate {
    enum ContentSource {
        case reference(ContextReferenceContentSource)
    }

    private final class AnimatingOutState {
        var currentContentScreenFrame: CGRect

        init(
            currentContentScreenFrame: CGRect
        ) {
            self.currentContentScreenFrame = currentContentScreenFrame
        }
    }

    private let _ready = Promise<Bool>()
    private var didSetReady: Bool = false
    var ready: Signal<Bool, NoError> {
        return self._ready.get()
    }

    private let getController: () -> ContextControllerProtocol?
    private let requestUpdate: (ContainedViewLayoutTransition) -> Void
    private let requestDismiss: (ContextMenuActionResult) -> Void
    private let requestAnimateOut: (ContextMenuActionResult, @escaping () -> Void) -> Void
    private let source: ContentSource

    private let dismissTapNode: ASDisplayNode
    private let dismissAccessibilityArea: AccessibilityAreaNode
    private let clippingNode: ASDisplayNode
    private let scroller: UIScrollView
    private let scrollNode: ASDisplayNode

    private let contentRectDebugNode: ASDisplayNode

    private var actionsContainerNode: ASDisplayNode
    private var hasActiveLiquidMorph = false
    private var liquidMorphReferenceInfo: ContextControllerReferenceViewInfo?
    private var liquidMorphReferenceRect: CGRect?
    private let actionsStackNode: ContextControllerActionsStackNodeImpl
    private let additionalActionsStackNode: ContextControllerActionsStackNode

    private var validLayout: ContainerViewLayout?
    /// Not in Telegram: `ContextController.Items.screenEdgeInset`.
    private var screenEdgeInset: CGFloat?
    /// Not in Telegram: `ContextController.Items.sourceOverhang`.
    private var sourceOverhang: CGFloat?
    private var animatingOutState: AnimatingOutState?

    private enum OverscrollMode {
        case unrestricted
        case topOnly
        case disabled
    }

    private var overscrollMode: OverscrollMode = .unrestricted

    init(
        getController: @escaping () -> ContextControllerProtocol?,
        requestUpdate: @escaping (ContainedViewLayoutTransition) -> Void,
        requestDismiss: @escaping (ContextMenuActionResult) -> Void,
        requestAnimateOut: @escaping (ContextMenuActionResult, @escaping () -> Void) -> Void,
        source: ContentSource
    ) {
        self.getController = getController
        self.requestUpdate = requestUpdate
        self.requestDismiss = requestDismiss
        self.requestAnimateOut = requestAnimateOut
        self.source = source

        self.dismissTapNode = ASDisplayNode()

        self.dismissAccessibilityArea = AccessibilityAreaNode()
        self.dismissAccessibilityArea.accessibilityTraits = .button
        self.dismissAccessibilityArea.accessibilityLabel = "Dismiss Context Menu"

        self.clippingNode = ASDisplayNode()
        self.clippingNode.clipsToBounds = true

        self.scroller = UIScrollView()
        self.scroller.canCancelContentTouches = true
        self.scroller.delaysContentTouches = false
        self.scroller.showsVerticalScrollIndicator = false
        self.scroller.contentInsetAdjustmentBehavior = .never
        self.scroller.alwaysBounceVertical = true

        self.scrollNode = ASDisplayNode()
        self.scrollNode.view.addGestureRecognizer(self.scroller.panGestureRecognizer)

        self.contentRectDebugNode = ASDisplayNode()
        self.contentRectDebugNode.isUserInteractionEnabled = false
        self.contentRectDebugNode.backgroundColor = UIColor.red.withAlphaComponent(0.2)

        self.actionsContainerNode = ASDisplayNode()
        self.actionsContainerNode.alpha = 0.0
        self.actionsStackNode = ContextControllerActionsStackNodeImpl(
            getController: getController,
            requestDismiss: { result in
                requestDismiss(result)
            },
            requestUpdate: requestUpdate
        )

        self.additionalActionsStackNode = ContextControllerActionsStackNodeImpl(
            getController: getController,
            requestDismiss: { result in
                requestDismiss(result)
            },
            requestUpdate: requestUpdate
        )

        super.init()

        self.view.addSubview(self.scroller)
        self.scroller.isHidden = true

        self.addSubnode(self.clippingNode)
        self.clippingNode.addSubnode(self.scrollNode)
        self.scrollNode.addSubnode(self.dismissTapNode)
        self.scrollNode.addSubnode(self.dismissAccessibilityArea)
        self.scrollNode.addSubnode(self.actionsContainerNode)
        self.actionsContainerNode.addSubnode(self.additionalActionsStackNode)
        self.actionsContainerNode.addSubnode(self.actionsStackNode)

        #if DEBUG
        //self.addSubnode(self.contentRectDebugNode)
        #endif

        self.scroller.delegate = self.wrappedScrollViewDelegate

        self.dismissTapNode.view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.dismissTapGesture(_:))))

        self.dismissAccessibilityArea.activate = { [weak self] in
            self?.requestDismiss(.default)

            return true
        }
    }

    @objc func dismissTapGesture(_ recognizer: UITapGestureRecognizer) {
        if case .ended = recognizer.state {
            self.requestDismiss(.default)
        }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if self.bounds.contains(point) {
            if let result = self.scrollNode.hitTest(self.view.convert(point, to: self.scrollNode.view), with: event) {
                return result
            }

            return nil
        } else {
            return nil
        }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        if scrollView.contentSize.height > scrollView.bounds.height {
            self.overscrollMode = .unrestricted
            self.scroller.alwaysBounceVertical = true
        } else {
            self.overscrollMode = .disabled
            self.scroller.alwaysBounceVertical = false
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        var adjustedBounds = scrollView.bounds
        var topOverscroll: CGFloat = 0.0

        switch self.overscrollMode {
        case .unrestricted:
            if adjustedBounds.origin.y < 0.0 {
                topOverscroll = -adjustedBounds.origin.y
            }
        case .disabled:
            break
        case .topOnly:
            if scrollView.contentSize.height <= scrollView.bounds.height {
                if adjustedBounds.origin.y > 0.0 {
                    adjustedBounds.origin.y = 0.0
                } else {
                    adjustedBounds.origin.y = floorToScreenPixels(adjustedBounds.origin.y * 0.35)
                    topOverscroll = -adjustedBounds.origin.y
                }
            } else {
                if adjustedBounds.origin.y < 0.0 {
                    adjustedBounds.origin.y = floorToScreenPixels(adjustedBounds.origin.y * 0.35)
                    topOverscroll = -adjustedBounds.origin.y
                } else if adjustedBounds.origin.y + adjustedBounds.height > scrollView.contentSize.height {
                    adjustedBounds.origin.y = scrollView.contentSize.height - adjustedBounds.height
                }
            }
        }
        let _ = topOverscroll
        self.scrollNode.bounds = adjustedBounds
    }

    func highlightGestureMoved(location: CGPoint, hover: Bool) {
        self.actionsStackNode.highlightGestureMoved(location: self.view.convert(location, to: self.actionsStackNode.view))
    }

    func highlightGestureFinished(performAction: Bool) {
        self.actionsStackNode.highlightGestureFinished(performAction: performAction)
    }

    func decreaseHighlightedIndex() {
        self.actionsStackNode.decreaseHighlightedIndex()
    }

    func increaseHighlightedIndex() {
        self.actionsStackNode.increaseHighlightedIndex()
    }

    func wantsDisplayBelowKeyboard() -> Bool {
        switch self.source {
        case let .reference(source):
            return source.forceDisplayBelowKeyboard
        }
    }

    func replaceItems(items: ContextController.Items, animated: Bool?) {
        self.actionsStackNode.usesClearGlass = items.usesClearGlass
        self.actionsStackNode.glassBlurRadius = items.glassBlurRadius
        self.actionsStackNode.glassCornerRadius = items.cornerRadius
        self.actionsStackNode.glassTopCornerRadius = items.topCornerRadius
        self.actionsStackNode.foldsIntoSource = items.foldsIntoSource
        self.screenEdgeInset = items.screenEdgeInset
        self.sourceOverhang = items.sourceOverhang
        if case .twoLists = items.content {
            let stackItems = makeContextControllerActionsStackItem(items: items)
            self.actionsStackNode.replace(item: stackItems.first!, animated: animated)
            self.additionalActionsStackNode.replace(item: stackItems.last!, animated: animated)
        } else {
            self.actionsStackNode.replace(item: makeContextControllerActionsStackItem(items: items).first!, animated: animated)
        }
    }

    func pushItems(items: ContextController.Items) {
        let currentScrollingState = self.getCurrentScrollingState()
        var positionLock: CGFloat?
        if !items.disablePositionLock {
            positionLock = self.getActionsStackPositionLock()
        }
        self.actionsStackNode.push(item: makeContextControllerActionsStackItem(items: items).first!, currentScrollingState: currentScrollingState, positionLock: positionLock, animated: true)
    }

    func popItems() {
        self.actionsStackNode.pop()
    }

    private func getCurrentScrollingState() -> CGFloat {
        return self.scrollNode.bounds.minY
    }

    private func getActionsStackPositionLock() -> CGFloat? {
        switch self.source {
        case .reference:
            return nil
        }
    }

    func update(
        theme: ContextMenuTheme,
        layout: ContainerViewLayout,
        transition: ContainedViewLayoutTransition,
        stateTransition: ContextControllerPresentationNodeStateTransition?
    ) {
        self.validLayout = layout

        let contentActionsSpacing: CGFloat = 7.0
        let actionsEdgeInset: CGFloat
        let actionsSideInset: CGFloat
        let topInset: CGFloat = layout.insets(options: .statusBar).top + 8.0
        let bottomInset: CGFloat = 10.0

        switch self.source {
        case .reference:
            actionsEdgeInset = self.screenEdgeInset ?? 16.0
            actionsSideInset = 6.0
        }

        transition.updateFrame(node: self.clippingNode, frame: CGRect(origin: CGPoint(), size: layout.size), beginWithCurrentState: true)
        if self.scrollNode.frame != CGRect(origin: CGPoint(), size: layout.size) {
            transition.updateFrame(node: self.scrollNode, frame: CGRect(origin: CGPoint(), size: layout.size), beginWithCurrentState: true)
            transition.updateFrame(view: self.scroller, frame: CGRect(origin: CGPoint(), size: layout.size), beginWithCurrentState: true)
        }

        let contentTopInset: CGFloat = topInset

        var contentParentGlobalFrame: CGRect
        var contentRect: CGRect
        var liquidMorphSource: (container: UIView, sourceRect: CGRect, sourcePath: UIBezierPath?)?
        // A morphing menu takes the source's place: it shares the source's top edge (bottom
        // edge when growing upward) and the side edge nearest the screen edge.
        var morphMenuAnchor: (sourceFrame: CGRect, growsUpward: Bool, alignsRight: Bool, centered: Bool)?

        switch self.source {
        case let .reference(reference):
            if let transitionInfo = reference.transitionInfo() ?? self.liquidMorphReferenceInfo {
                let referenceView = transitionInfo.referenceView
                let sourceRect = referenceView.bounds.inset(by: transitionInfo.insets)
                if ContextControllerActionsStackNodeImpl.supportsLiquidMorph, referenceView.morphsIntoContextMenu, referenceView.window != nil, !sourceRect.isEmpty, !sourceRect.isInfinite, !sourceRect.isNull {
                    var sourcePath = transitionInfo.sourcePath ?? ContextReferenceContentNode.sourcePath(for: referenceView)
                    if sourcePath == nil, let extractable = referenceView as? ContextExtractableContainer {
                        sourcePath = UIBezierPath(roundedRect: sourceRect, cornerRadius: extractable.normalState.cornerRadius)
                    } else if sourcePath == nil, let mask = referenceView.layer.mask as? CAShapeLayer, let path = mask.path, CATransform3DIsAffine(mask.transform) {
                        var transform = CGAffineTransform(translationX: -mask.bounds.minX - mask.bounds.width * mask.anchorPoint.x, y: -mask.bounds.minY - mask.bounds.height * mask.anchorPoint.y)
                        transform = transform.concatenating(mask.affineTransform())
                        transform = transform.concatenating(CGAffineTransform(translationX: mask.position.x, y: mask.position.y))
                        if let path = path.copy(using: &transform) {
                            sourcePath = UIBezierPath(cgPath: path)
                        }
                    } else if sourcePath == nil, referenceView.layer.cornerRadius > 0.0 {
                        sourcePath = UIBezierPath(roundedRect: sourceRect, cornerRadius: referenceView.layer.cornerRadius)
                    }
                    liquidMorphSource = (referenceView, sourceRect, sourcePath)
                    self.liquidMorphReferenceInfo = transitionInfo
                }

                let referenceRect: CGRect
                if referenceView.window == nil, let cachedRect = self.liquidMorphReferenceRect {
                    referenceRect = cachedRect
                } else {
                    referenceRect = convertFrame(referenceView.bounds.inset(by: transitionInfo.insets), from: referenceView, to: self.view)
                    self.liquidMorphReferenceRect = referenceRect
                }
                // Keep the placement for the menu's lifetime even if the source stops opting in.
                if liquidMorphSource != nil || self.hasActiveLiquidMorph {
                    morphMenuAnchor = (referenceRect, transitionInfo.actionsPosition == .top, referenceRect.midX >= layout.size.width * 0.5, transitionInfo.centersMorphedActions)
                }
                contentRect = referenceRect.insetBy(dx: -2.0, dy: 0.0)
                contentRect.size.width += 5.0
                contentParentGlobalFrame = CGRect(origin: CGPoint(x: 0.0, y: contentRect.minY), size: CGSize(width: layout.size.width, height: contentRect.height))
            } else {
                return
            }
        }

        self.actionsContainerNode.alpha = 1.0

        var defaultScrollY: CGFloat = 0.0
        if self.animatingOutState == nil {
            let actionsConstrainedHeight: CGFloat
            if let actionsPositionLock = self.actionsStackNode.topPositionLock {
                actionsConstrainedHeight = layout.size.height - bottomInset - layout.intrinsicInsets.bottom - actionsPositionLock
            } else if let morphMenuAnchor {
                if morphMenuAnchor.growsUpward {
                    actionsConstrainedHeight = morphMenuAnchor.sourceFrame.maxY - contentTopInset
                } else {
                    actionsConstrainedHeight = layout.size.height - morphMenuAnchor.sourceFrame.minY - bottomInset - layout.intrinsicInsets.bottom
                }
            } else {
                if case let .reference(reference) = self.source, reference.keepInPlace {
                    actionsConstrainedHeight = layout.size.height - contentRect.maxY - contentActionsSpacing - bottomInset - layout.intrinsicInsets.bottom
                } else {
                    actionsConstrainedHeight = layout.size.height - contentTopInset - contentRect.height - contentActionsSpacing - bottomInset - layout.intrinsicInsets.bottom
                }
            }

            let actionsStackPresentation: ContextControllerActionsStackNode.Presentation = .inline

            let additionalActionsSize = self.additionalActionsStackNode.update(
                theme: theme,
                constrainedSize: CGSize(width: layout.size.width, height: actionsConstrainedHeight),
                presentation: .additional,
                transition: transition
            )
            self.additionalActionsStackNode.isHidden = additionalActionsSize.height.isZero

            let actionsSize = self.actionsStackNode.update(
                theme: theme,
                constrainedSize: CGSize(width: layout.size.width, height: actionsConstrainedHeight),
                presentation: actionsStackPresentation,
                transition: transition
            )

            transition.updateAlpha(node: self.actionsStackNode, alpha: 1.0)

            transition.updateFrame(node: self.contentRectDebugNode, frame: contentRect, beginWithCurrentState: true)

            var totalActionsHeight: CGFloat = actionsSize.height
            if additionalActionsSize.height != 0.0 {
                totalActionsHeight += 10.0 + additionalActionsSize.height
            }

            var actionsFrame: CGRect
            if case let .reference(source) = self.source, let actionsPosition = (source.transitionInfo() ?? self.liquidMorphReferenceInfo)?.actionsPosition, case .top = actionsPosition {
                actionsFrame = CGRect(origin: CGPoint(x: actionsSideInset, y: contentRect.minY - contentActionsSpacing - totalActionsHeight), size: actionsSize)
            } else {
                actionsFrame = CGRect(origin: CGPoint(x: actionsSideInset, y: contentRect.maxY + contentActionsSpacing), size: actionsSize)
            }

            if contentRect.midX < layout.size.width / 2.0 {
                actionsFrame.origin.x = contentParentGlobalFrame.minX + contentRect.minX + actionsSideInset - 4.0
            } else {
                switch self.source {
                case .reference:
                    actionsFrame.origin.x = floor(contentParentGlobalFrame.minX + contentRect.midX - actionsFrame.width / 2.0)
                    if actionsFrame.maxX > layout.size.width - actionsEdgeInset {
                        actionsFrame.origin.x = layout.size.width - actionsEdgeInset - actionsFrame.width
                    }
                    if actionsFrame.minX < actionsEdgeInset {
                        actionsFrame.origin.x = actionsEdgeInset
                    }
                }
            }
            if actionsFrame.maxX > layout.size.width - actionsEdgeInset {
                actionsFrame.origin.x = layout.size.width - actionsEdgeInset - actionsFrame.width
            }
            if actionsFrame.minX < actionsEdgeInset {
                actionsFrame.origin.x = actionsEdgeInset
            }

            if let morphMenuAnchor {
                let sourceFrame = morphMenuAnchor.sourceFrame
                if morphMenuAnchor.centered {
                    actionsFrame.origin.x = floor((layout.size.width - actionsFrame.width) * 0.5)
                } else {
                    actionsFrame.origin.x = morphMenuAnchor.alignsRight ? sourceFrame.maxX - actionsFrame.width : sourceFrame.minX
                }
                actionsFrame.origin.x = max(actionsEdgeInset, min(layout.size.width - actionsEdgeInset - actionsFrame.width, actionsFrame.origin.x))
                let overhang = self.sourceOverhang ?? 0.0
                actionsFrame.origin.y = morphMenuAnchor.growsUpward ? sourceFrame.maxY - actionsFrame.height + overhang : sourceFrame.minY - overhang
            } else if case let .reference(reference) = self.source, let transitionInfo = reference.transitionInfo() ?? self.liquidMorphReferenceInfo, let customPosition = transitionInfo.customPosition {
                actionsFrame = actionsFrame.offsetBy(dx: customPosition.x, dy: customPosition.y)
            }

            var additionalActionsFrame: CGRect
            let combinedActionsFrame: CGRect
            if additionalActionsSize.height > 0.0 {
                if let morphMenuAnchor {
                    // The morphing stack stays on the source; the additional one follows it.
                    let additionalX: CGFloat
                    if morphMenuAnchor.centered {
                        additionalX = floor((layout.size.width - additionalActionsSize.width) * 0.5)
                    } else {
                        additionalX = morphMenuAnchor.alignsRight ? actionsFrame.maxX - additionalActionsSize.width : actionsFrame.minX
                    }
                    let additionalY = morphMenuAnchor.growsUpward ? actionsFrame.minY - 10.0 - additionalActionsSize.height : actionsFrame.maxY + 10.0
                    additionalActionsFrame = CGRect(origin: CGPoint(x: additionalX, y: additionalY), size: additionalActionsSize)
                } else {
                    additionalActionsFrame = CGRect(origin: actionsFrame.origin, size: additionalActionsSize)
                    actionsFrame = actionsFrame.offsetBy(dx: 0.0, dy: additionalActionsSize.height + 10.0)
                }
                combinedActionsFrame = actionsFrame.union(additionalActionsFrame)
            } else {
                additionalActionsFrame = CGRect(origin: actionsFrame.origin, size: additionalActionsSize)
                combinedActionsFrame = actionsFrame
            }

            transition.updateFrame(node: self.actionsContainerNode, frame: combinedActionsFrame)
            transition.updateFrame(node: self.actionsStackNode, frame: actionsFrame.offsetBy(dx: -combinedActionsFrame.minX, dy: -combinedActionsFrame.minY), beginWithCurrentState: true)
            transition.updateFrame(node: self.additionalActionsStackNode, frame: additionalActionsFrame.offsetBy(dx: -combinedActionsFrame.minX, dy: -combinedActionsFrame.minY), beginWithCurrentState: true)

            let contentHeight: CGFloat
            if self.actionsStackNode.topPositionLock != nil {
                contentHeight = layout.size.height
            } else {
                contentHeight = combinedActionsFrame.maxY + bottomInset + layout.intrinsicInsets.bottom
            }
            let contentSize = CGSize(width: layout.size.width, height: contentHeight)

            if self.scroller.contentSize != contentSize {
                let previousContentOffset = self.scroller.contentOffset
                self.scroller.contentSize = contentSize
                if let storedScrollingState = self.actionsStackNode.storedScrollingState {
                    self.actionsStackNode.clearStoredScrollingState()

                    self.scroller.contentOffset = CGPoint(x: 0.0, y: storedScrollingState)
                }
                if case .none = stateTransition, transition.isAnimated {
                    let contentOffset = self.scroller.contentOffset
                    transition.animateOffsetAdditive(layer: self.scrollNode.layer, offset: previousContentOffset.y - contentOffset.y)
                }
            }

            self.actionsStackNode.updatePanSelection(isEnabled: contentSize.height <= layout.size.height)
            // Not upstream: a menu that fits has nothing to scroll (`overscrollMode` turns `.disabled` on the first
            // drag anyway), so the pan is off and can't cancel the touches of controls in a custom page (the News
            // tuning panel's sliders) when a drag on them turns vertical.
            self.scroller.isScrollEnabled = contentSize.height > layout.size.height

            defaultScrollY = contentSize.height - layout.size.height
            if defaultScrollY < 0.0 {
                defaultScrollY = 0.0
            }

            self.dismissTapNode.frame = CGRect(origin: CGPoint(), size: CGSize(width: contentSize.width, height: max(contentSize.height, layout.size.height)))
            self.dismissAccessibilityArea.frame = CGRect(origin: CGPoint(), size: CGSize(width: contentSize.width, height: max(contentSize.height, layout.size.height)))
        }

        switch stateTransition {
        case .animateIn:
            let actionsSize = self.actionsContainerNode.bounds.size

            let duration: Double = 0.42
            let springDamping: CGFloat = 104.0

            self.scroller.contentOffset = CGPoint(x: 0.0, y: defaultScrollY)

            let animationInContentYDistance: CGFloat = 0.0
            let currentContentScreenFrame: CGRect = contentRect

            if let liquidMorphSource {
                self.hasActiveLiquidMorph = true
                self.additionalActionsStackNode.alpha = 0.0
                self.actionsStackNode.animateIn(from: liquidMorphSource.container, sourceRect: liquidMorphSource.sourceRect, sourcePath: liquidMorphSource.sourcePath, alongsideAnimations: { [weak self] in
                    self?.additionalActionsStackNode.alpha = 1.0
                })
            } else {
                self.actionsContainerNode.layer.animateAlpha(from: 0.0, to: self.actionsContainerNode.alpha, duration: 0.05)
                self.actionsContainerNode.layer.animateSpring(
                    from: 0.01 as NSNumber,
                    to: 1.0 as NSNumber,
                    keyPath: "transform.scale",
                    duration: duration,
                    delay: 0.0,
                    initialVelocity: 0.0,
                    damping: springDamping,
                    additive: false
                )

                var actionsPositionDeltaXDistance: CGFloat = 0.0
                if case .reference = self.source {
                    actionsPositionDeltaXDistance = currentContentScreenFrame.midX - self.actionsContainerNode.frame.midX
                }

                let actionsVerticalTransitionDirection: CGFloat
                if contentRect.minY < self.actionsContainerNode.frame.minY {
                    actionsVerticalTransitionDirection = -1.0
                } else {
                    actionsVerticalTransitionDirection = 1.0
                }
                let actionsPositionDeltaYDistance = -animationInContentYDistance + actionsVerticalTransitionDirection * actionsSize.height / 2.0 - contentActionsSpacing
                self.actionsContainerNode.layer.animateSpring(
                    from: NSValue(cgPoint: CGPoint(x: actionsPositionDeltaXDistance, y: actionsPositionDeltaYDistance)),
                    to: NSValue(cgPoint: CGPoint()),
                    keyPath: "position",
                    duration: duration,
                    delay: 0.0,
                    initialVelocity: 0.0,
                    damping: springDamping,
                    additive: true
                )

                self.actionsStackNode.animateIn()
            }
        case let .animateOut(result, completion):
            let actionsSize = self.actionsContainerNode.bounds.size

            let duration: Double
            let timingFunction: String
            switch result {
            case .default, .dismissWithoutContent:
                duration = 0.2
                timingFunction = CAMediaTimingFunctionName.easeInEaseOut.rawValue
            case let .custom(customTransition):
                switch customTransition {
                case let .animated(customDuration, curve):
                    duration = customDuration
                    timingFunction = curve.timingFunction
                case .immediate:
                    duration = 0.2
                    timingFunction = CAMediaTimingFunctionName.easeInEaseOut.rawValue
                }
            }

            let currentContentScreenFrame: CGRect

            switch self.source {
            case let .reference(source):
                if let putBackInfo = source.transitionInfo() ?? self.liquidMorphReferenceInfo {
                    self.clippingNode.layer.animateFrame(from: CGRect(origin: CGPoint(), size: layout.size), to: CGRect(origin: CGPoint(x: 0.0, y: putBackInfo.contentAreaInScreenSpace.minY), size: CGSize(width: layout.size.width, height: putBackInfo.contentAreaInScreenSpace.height)), duration: duration, timingFunction: timingFunction, removeOnCompletion: false)
                    self.clippingNode.layer.animateBoundsOriginYAdditive(from: 0.0, to: putBackInfo.contentAreaInScreenSpace.minY, duration: duration, timingFunction: timingFunction, removeOnCompletion: false)

                    if putBackInfo.referenceView.window == nil, let cachedRect = self.liquidMorphReferenceRect {
                        currentContentScreenFrame = cachedRect
                    } else {
                        currentContentScreenFrame = convertFrame(putBackInfo.referenceView.bounds.inset(by: putBackInfo.insets), from: putBackInfo.referenceView, to: self.view)
                    }
                } else {
                    return
                }
            }

            self.animatingOutState = AnimatingOutState(
                currentContentScreenFrame: currentContentScreenFrame
            )

            let currentContentLocalFrame = convertFrame(contentRect, from: self.scrollNode.view, to: self.view)

            let animationInContentYDistance: CGFloat

            switch result {
            case .default, .custom:
                animationInContentYDistance = currentContentLocalFrame.minY - currentContentScreenFrame.minY
            case .dismissWithoutContent:
                animationInContentYDistance = 0.0
            }

            let actionsVerticalTransitionDirection: CGFloat
            if contentRect.minY < self.actionsContainerNode.frame.minY {
                actionsVerticalTransitionDirection = -1.0
            } else {
                actionsVerticalTransitionDirection = 1.0
            }

            let completeWithActionStack = true

            if self.hasActiveLiquidMorph {
                // The source resolved in this pass, as the opening resolved it: an action applied before the menu
                // closes can have resized it.
                let currentSource = liquidMorphSource.map { (view: $0.container, sourceRect: $0.sourceRect, sourcePath: $0.sourcePath) }
                self.actionsStackNode.animateOut(currentSource: currentSource, alongsideAnimations: { [weak self] in
                    self?.additionalActionsStackNode.alpha = 0.0
                }, completion: { [weak self] in
                    self?.hasActiveLiquidMorph = false
                    self?.liquidMorphReferenceInfo = nil
                    self?.liquidMorphReferenceRect = nil
                    if completeWithActionStack {
                        completion()
                    }
                })
            } else {
                self.actionsContainerNode.layer.animateAlpha(from: self.actionsContainerNode.alpha, to: 0.0, duration: duration, removeOnCompletion: false)
                self.actionsContainerNode.layer.animate(
                    from: 1.0 as NSNumber,
                    to: 0.01 as NSNumber,
                    keyPath: "transform.scale",
                    timingFunction: timingFunction,
                    duration: duration,
                    delay: 0.0,
                    removeOnCompletion: false,
                    completion: { _ in
                        if completeWithActionStack {
                            completion()
                        }
                    }
                )

                var actionsPositionDeltaXDistance: CGFloat = 0.0
                if case .reference = self.source {
                    actionsPositionDeltaXDistance = currentContentScreenFrame.midX - self.actionsContainerNode.frame.midX
                }
                let actionsPositionDeltaYDistance = -animationInContentYDistance + actionsVerticalTransitionDirection * actionsSize.height / 2.0 - contentActionsSpacing
                self.actionsContainerNode.layer.animate(
                    from: NSValue(cgPoint: CGPoint()),
                    to: NSValue(cgPoint: CGPoint(x: actionsPositionDeltaXDistance, y: actionsPositionDeltaYDistance)),
                    keyPath: "position",
                    timingFunction: timingFunction,
                    duration: duration,
                    delay: 0.0,
                    removeOnCompletion: false,
                    additive: true
                )
            }
        case .none:
            break
        }
    }
}
