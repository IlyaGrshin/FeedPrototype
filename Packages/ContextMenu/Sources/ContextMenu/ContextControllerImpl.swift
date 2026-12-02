// Ported from Telegram-iOS submodules/TelegramUI/Components/ContextControllerImpl/Sources/ContextControllerImpl.swift
// (commit in VENDORED). Kept: `ContextControllerNode` on its `ContextSourceContainer` path (animate in/out, items,
// push/pop, hit testing, dismiss for cancel) and `ContextControllerImpl`'s API (dismiss variants, items, theme).
// Stripped: the legacy implementation (`ContextActionsContainerNode`, the blur/dim views, the long-press gesture
// continuation, hover), reactions, undo overlays, keyboard shortcuts.
//
// Presentation: Telegram's controller is a Display `ViewController` presented by its `WindowHost`; the app has
// neither (its navigation is its own UIView port under a SwiftUI hosting controller), so `ContextControllerImpl`
// is a plain object that puts its node's view straight into the source's window, full screen above the app's
// content, and lays it out from that window (`ContainerViewLayout` from its bounds, safe area and status bar).
// It stays in the same window as the source: UIKit's liquid morph pairs a preview of the source with the menu,
// and the menu has to sit above everything else the morph passes over. It keeps itself alive until dismissed.
import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit

func convertFrame(_ frame: CGRect, from fromView: UIView, to toView: UIView) -> CGRect {
    let sourceWindowFrame = fromView.convert(frame, to: nil)
    var targetWindowFrame = toView.convert(sourceWindowFrame, from: nil)

    if let fromWindow = fromView.window, let toWindow = toView.window {
        targetWindowFrame.origin.x += toWindow.bounds.width - fromWindow.bounds.width
    }
    return targetWindowFrame
}

final class ContextControllerNode: ASDisplayNode {
    private weak var controller: ContextControllerImpl?
    private var theme: ContextMenuTheme

    private let configuration: ContextController.Configuration

    let beginDismiss: (ContextMenuActionResult) -> Void
    private let beganAnimatingOut: () -> Void
    var dismissedForCancel: (() -> Void)?
    private let getController: () -> ContextControllerProtocol?

    let itemsReady = Promise<Bool>()
    let contentReady = Promise<Bool>()

    private var validLayout: ContainerViewLayout?

    private var sourceContainer: ContextSourceContainer?

    private var didCompleteAnimationIn = false

    private let hapticFeedback = HapticFeedback()

    private var isAnimatingOut = false

    var overlayWantsToBeBelowKeyboard: Bool {
        guard let sourceContainer = self.sourceContainer else {
            return false
        }
        return sourceContainer.overlayWantsToBeBelowKeyboard
    }

    init(
        controller: ContextControllerImpl,
        theme: ContextMenuTheme,
        configuration: ContextController.Configuration,
        beginDismiss: @escaping (ContextMenuActionResult) -> Void,
        beganAnimatingOut: @escaping () -> Void
    ) {
        self.controller = controller
        self.theme = theme
        self.configuration = configuration
        self.beginDismiss = beginDismiss
        self.beganAnimatingOut = beganAnimatingOut

        self.getController = { [weak controller] in
            return controller
        }

        super.init()

        self.initializeContent()
    }

    private func initializeContent() {
        if let controller = self.controller {
            let sourceContainer = ContextSourceContainer(controller: controller, configuration: self.configuration)
            self.contentReady.set(sourceContainer.ready.get())
            self.itemsReady.set(.single(true))
            self.sourceContainer = sourceContainer
            self.addSubnode(sourceContainer)
        }
    }

    func animateIn() {
        self.hapticFeedback.impact()

        if let sourceContainer = self.sourceContainer {
            self.didCompleteAnimationIn = true
            sourceContainer.animateIn()
            return
        }
    }

    func animateOut(result initialResult: ContextMenuActionResult, completion: @escaping () -> Void) {
        self.isUserInteractionEnabled = false

        self.beganAnimatingOut()

        if let sourceContainer = self.sourceContainer {
            sourceContainer.animateOut(result: initialResult, completion: completion)
            return
        }
        completion()
    }

    func getActionsMinHeight() -> ContextController.ActionsHeight? {
        return nil
    }

    func setItemsSignal(items: Signal<ContextController.Items, NoError>, minHeight: ContextController.ActionsHeight?, animated: Bool) {
        if let sourceContainer = self.sourceContainer {
            sourceContainer.setItems(items: items, animated: animated)
        }
    }

    func pushItems(items: Signal<ContextController.Items, NoError>) {
        if let sourceContainer = self.sourceContainer {
            sourceContainer.pushItems(items: items)
        }
    }

    func popItems() {
        if let sourceContainer = self.sourceContainer {
            sourceContainer.popItems()
        }
    }

    func updateTheme(theme: ContextMenuTheme) {
        self.theme = theme

        if let validLayout = self.validLayout {
            self.updateLayout(layout: validLayout, transition: .immediate)
        }
    }

    func updateLayout(layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        if self.isAnimatingOut {
            return
        }

        self.validLayout = layout

        if let sourceContainer = self.sourceContainer {
            transition.updateFrame(node: sourceContainer, frame: CGRect(origin: CGPoint(), size: layout.size))
            sourceContainer.update(
                theme: self.theme,
                layout: layout,
                transition: transition
            )
            return
        }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if !self.bounds.contains(point) {
            return nil
        }
        if !self.isUserInteractionEnabled {
            return nil
        }

        if let controller = self.getController() as? ContextControllerImpl, let passthroughHitTest = controller.passthroughHitTest, let result = passthroughHitTest(self.view.convert(point, to: nil)) {
            return result
        }

        if let sourceContainer = self.sourceContainer {
            return sourceContainer.hitTest(self.view.convert(point, to: sourceContainer.view), with: event)
        }

        return nil
    }

    fileprivate func performHighlightedAction() {
        self.sourceContainer?.performHighlightedAction()
    }

    fileprivate func decreaseHighlightedIndex() {
        self.sourceContainer?.decreaseHighlightedIndex()
    }

    fileprivate func increaseHighlightedIndex() {
        self.sourceContainer?.increaseHighlightedIndex()
    }
}

public final class ContextControllerImpl: ContextController {
    private var theme: ContextMenuTheme
    private let configuration: ContextController.Configuration

    private let _ready = Promise<Bool>()
    public var ready: Promise<Bool> {
        return self._ready
    }

    private var animatedDidAppear = false
    private var wasDismissed = false

    private var _controllerNode: ContextControllerNode?
    var controllerNode: ContextControllerNode {
        if let current = self._controllerNode {
            return current
        }
        let node = ContextControllerNode(controller: self, theme: self.theme, configuration: self.configuration, beginDismiss: { [weak self] result in
            self?.dismiss(result: result, completion: nil)
        }, beganAnimatingOut: {
        })
        node.dismissedForCancel = self.dismissedForCancel
        self._controllerNode = node

        self._ready.set(combineLatest(queue: .mainQueue(), node.itemsReady.get(), node.contentReady.get())
        |> map { values in
            return values.0 && values.1
        })
        return node
    }

    public var dismissed: (() -> Void)?
    public var dismissedForCancel: (() -> Void)? {
        didSet {
            self._controllerNode?.dismissedForCancel = self.dismissedForCancel
        }
    }

    public var useComplexItemsTransitionAnimation = false
    public var immediateItemsTransitionAnimation = false

    public var passthroughHitTest: ((CGPoint) -> UIView?)?

    private var shouldBeDismissedDisposable: Disposable?
    private var readyDisposable: Disposable?

    /// The presented controllers: a controller keeps itself alive from `present(in:)` until its node has animated out.
    private static var presented: [ObjectIdentifier: ContextControllerImpl] = [:]
    /// How long a close may take before the menu leaves the window without UIKit's word (it reports a morph about
    /// a second after a close).
    private static let animateOutDeadline: Double = 3.0
    private weak var hostWindow: UIWindow?
    private var layoutObserver: NSKeyValueObservation?

    public init(
        theme: ContextMenuTheme,
        configuration: ContextController.Configuration
    ) {
        self.theme = theme
        self.configuration = configuration

        if let mainSource = configuration.sources.first(where: { $0.id == configuration.initialId }) {
            switch mainSource.source {
            case let .reference(referenceSource):
                self.shouldBeDismissedDisposable = (referenceSource.shouldBeDismissed
                |> filter { $0 }
                |> take(1)
                |> deliverOnMainQueue).start(next: { [weak self] _ in
                    guard let strongSelf = self else {
                        return
                    }
                    strongSelf.dismiss(result: .default, completion: {})
                }).strict()
            }
        }
    }

    deinit {
        self.shouldBeDismissedDisposable?.dispose()
        self.readyDisposable?.dispose()
    }

    /// Shows the menu full screen in `window` (above its root view, so above the app's content but under the
    /// keyboard: an app window can't go above it) and animates it in once its items are ready.
    public func present(in window: UIWindow) {
        guard self.hostWindow == nil, !self.wasDismissed else {
            return
        }
        self.hostWindow = window
        Self.presented[ObjectIdentifier(self)] = self

        let node = self.controllerNode
        window.addSubview(node.view)
        node.frame = window.bounds
        node.updateLayout(layout: self.containerLayout(window: window), transition: .immediate)

        // The window's bounds change on rotation only (the app is portrait); follow them anyway.
        self.layoutObserver = window.observe(\.bounds, options: [.new]) { [weak self] window, _ in
            DispatchQueue.main.async {
                guard let self, let node = self._controllerNode else {
                    return
                }
                node.frame = window.bounds
                node.updateLayout(layout: self.containerLayout(window: window), transition: .immediate)
            }
        }

        self.readyDisposable = (self._ready.get()
        |> filter { $0 }
        |> take(1)
        |> deliverOnMainQueue).start(next: { [weak self] _ in
            guard let self else {
                return
            }
            if !self.wasDismissed && !self.animatedDidAppear {
                self.animatedDidAppear = true
                self.controllerNode.animateIn()
            }
        })
    }

    private func containerLayout(window: UIWindow) -> ContainerViewLayout {
        let size = window.bounds.size
        let safeInsets = window.safeAreaInsets
        let statusBarHeight = window.windowScene?.statusBarManager?.statusBarFrame.height ?? safeInsets.top
        return ContainerViewLayout(
            size: size,
            metrics: LayoutMetrics(widthClass: .compact, heightClass: .regular, orientation: size.width > size.height ? .landscapeRight : .portrait),
            deviceMetrics: DeviceMetrics(screenSize: window.screen.bounds.size, scale: window.screen.scale, statusBarHeight: statusBarHeight, onScreenNavigationHeight: nil),
            intrinsicInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: safeInsets.bottom, right: 0.0),
            safeInsets: UIEdgeInsets(top: 0.0, left: safeInsets.left, bottom: 0.0, right: safeInsets.right),
            reservedCorners: .none,
            division: nil,
            additionalInsets: UIEdgeInsets(),
            statusBarHeight: statusBarHeight,
            inputHeight: nil,
            inputHeightIsInteractivellyChanging: false,
            inVoiceOver: UIAccessibility.isVoiceOverRunning,
            presentedInFormSheet: false
        )
    }

    private func removeFromWindow() {
        self.layoutObserver = nil
        self._controllerNode?.view.removeFromSuperview()
        Self.presented[ObjectIdentifier(self)] = nil
        let animatedOut = self.animatedOut
        self.animatedOut = nil
        animatedOut?()
    }

    /// Not in Telegram: called once the menu has animated out and left the window (with the liquid morph, when
    /// UIKit reports it complete, about a second after it looks done).
    public var animatedOut: (() -> Void)?

    public func getActionsMinHeight() -> ContextController.ActionsHeight? {
        return self._controllerNode?.getActionsMinHeight()
    }

    public func setItems(_ items: Signal<ContextController.Items, NoError>, minHeight: ContextController.ActionsHeight?, animated: Bool) {
        self.immediateItemsTransitionAnimation = false
        self.controllerNode.setItemsSignal(items: items, minHeight: minHeight, animated: animated)
    }

    public func pushItems(items: Signal<ContextController.Items, NoError>) {
        self._controllerNode?.pushItems(items: items)
    }

    public func popItems() {
        self._controllerNode?.popItems()
    }

    public func updateTheme(theme: ContextMenuTheme) {
        self.theme = theme
        self._controllerNode?.updateTheme(theme: theme)
    }

    public func dismiss(result: ContextMenuActionResult, completion: (() -> Void)?) {
        if !self.wasDismissed {
            self.wasDismissed = true

            guard self.animatedDidAppear, let node = self._controllerNode else {
                self.removeFromWindow()
                completion?()
                self.dismissed?()
                return
            }
            var finished = false
            let finish = { [self] in
                guard !finished else { return }
                finished = true
                self.removeFromWindow()
                completion?()
            }
            node.animateOut(result: result, completion: finish)
            // Not in Telegram: UIKit sometimes never reports a closing liquid morph complete, which kept the menu's
            // invisible view in the window and the controller presented for good (a source that waits for its menu
            // to go never opened it again). Well after any close has settled, it goes regardless.
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.animateOutDeadline, execute: finish)
            self.dismissed?()
        }
    }

    public func dismiss(completion: (() -> Void)? = nil) {
        self.dismiss(result: .default, completion: completion)
    }

    public func dismissWithCustomTransition(transition: ContainedViewLayoutTransition, completion: (() -> Void)? = nil) {
        self.dismiss(result: .custom(transition), completion: nil)
    }

    public func dismissWithoutContent() {
        self.dismiss(result: .dismissWithoutContent, completion: nil)
    }

    public func dismissNow() {
        self.wasDismissed = true
        self.removeFromWindow()
        self.dismissed?()
    }
}
