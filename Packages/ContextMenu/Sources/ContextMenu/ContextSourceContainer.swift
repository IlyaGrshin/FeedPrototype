// Ported from Telegram-iOS submodules/TelegramUI/Components/ContextControllerImpl/Sources/ContextSourceContainer.swift
// (commit in VENDORED). Kept: `Source` (one presentation node per source, its items subscription, animate in/out,
// push/pop) and the full-screen background that catches the taps outside the menu. Stripped: the location/
// extracted/controller sources, reactions, and the multi-source chrome (tab selector, footer, close button and the
// pan between sources: their components are Telegram's `TabSelectorComponent`/`PlainButtonComponent`/
// `MultilineTextComponent`), so the menu has one source.
import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit

// A 1x1 fully transparent image, used as layer contents purely so that the layer renders and therefore
// takes part in touch delivery. Stretched by the layer's default `contentsGravity`, and invisible.
private let transparentHitTestImage: UIImage = {
    let size = CGSize(width: 1.0, height: 1.0)
    UIGraphicsBeginImageContextWithOptions(size, false, 1.0)
    let image = UIGraphicsGetImageFromCurrentImageContext()
    UIGraphicsEndImageContext()
    return image ?? UIImage()
}()

final class ContextSourceContainer: ASDisplayNode {
    final class Source {
        weak var controller: ContextControllerImpl?

        let id: AnyHashable
        let title: String
        let source: ContextContentSource

        private var _presentationNode: ContextControllerPresentationNode?
        var presentationNode: ContextControllerPresentationNode {
            return self._presentationNode!
        }

        var currentPresentationStateTransition: ContextControllerPresentationNodeStateTransition?

        var validLayout: ContainerViewLayout?
        var theme: ContextMenuTheme?
        var delayLayoutUpdate: Bool = false
        var isAnimatingOut: Bool = false

        var itemsDisposables = DisposableSet()

        let ready = Promise<Bool>()
        private let contentReady = Promise<Bool>()
        private let actionsReady = Promise<Bool>()

        init(
            controller: ContextControllerImpl,
            id: AnyHashable,
            title: String,
            source: ContextContentSource,
            items: Signal<ContextController.Items, NoError>
        ) {
            self.controller = controller
            self.id = id
            self.title = title
            self.source = source

            self.ready.set(combineLatest(queue: .mainQueue(), self.contentReady.get(), self.actionsReady.get())
            |> map { a, b -> Bool in
                return a && b
            }
            |> distinctUntilChanged)

            switch source {
            case let .reference(source):
                self.contentReady.set(.single(true))

                let presentationNode = ContextControllerExtractedPresentationNode(
                    getController: { [weak self] in
                        guard let self else {
                            return nil
                        }
                        return self.controller
                    },
                    requestUpdate: { [weak self] transition in
                        guard let self else {
                            return
                        }
                        self.update(transition: transition)
                    },
                    requestDismiss: { [weak self] result in
                        guard let self, let controller = self.controller else {
                            return
                        }
                        controller.controllerNode.dismissedForCancel?()
                        controller.controllerNode.beginDismiss(result)
                    },
                    requestAnimateOut: { [weak self] result, completion in
                        guard let self, let controller = self.controller else {
                            return
                        }
                        controller.controllerNode.animateOut(result: result, completion: completion)
                    },
                    source: .reference(source)
                )
                self._presentationNode = presentationNode
            }

            self.itemsDisposables.add((items |> deliverOnMainQueue).start(next: { [weak self] items in
                guard let self else {
                    return
                }

                self.setItems(items: items, animated: nil)
                self.actionsReady.set(.single(true))
            }))
        }

        deinit {
            self.itemsDisposables.dispose()
        }

        func animateIn() {
            self.currentPresentationStateTransition = .animateIn
            self.update(transition: .animated(duration: 0.5, curve: .spring))
        }

        func animateOut(result: ContextMenuActionResult, completion: @escaping () -> Void) {
            self.currentPresentationStateTransition = .animateOut(result: result, completion: completion)
            if let _ = self.validLayout {
                if case let .custom(transition) = result {
                    self.delayLayoutUpdate = true
                    Queue.mainQueue().after(0.1) {
                        self.delayLayoutUpdate = false
                        self.update(transition: transition)
                        self.isAnimatingOut = true
                    }
                } else {
                    self.update(transition: .animated(duration: 0.35, curve: .easeInOut))
                }
            }
        }

        func setItems(items: Signal<ContextController.Items, NoError>, animated: Bool) {
            self.itemsDisposables.dispose()
            self.itemsDisposables = DisposableSet()
            self.itemsDisposables.add((items
            |> deliverOnMainQueue).start(next: { [weak self] items in
                guard let self else {
                    return
                }
                self.setItems(items: items, animated: animated)
            }))
        }

        func setItems(items: ContextController.Items, animated: Bool?) {
            self.presentationNode.replaceItems(items: items, animated: animated)
        }

        func pushItems(items: Signal<ContextController.Items, NoError>) {
            self.itemsDisposables.add((items
            |> deliverOnMainQueue).start(next: { [weak self] items in
                guard let self else {
                    return
                }
                self.presentationNode.pushItems(items: items)
            }))
        }

        func popItems() {
            self.itemsDisposables.removeLast()
            self.presentationNode.popItems()
        }

        func update(transition: ContainedViewLayoutTransition) {
            guard let validLayout = self.validLayout else {
                return
            }
            guard let theme = self.theme else {
                return
            }
            self.update(theme: theme, layout: validLayout, transition: transition)
        }

        func update(
            theme: ContextMenuTheme,
            layout: ContainerViewLayout,
            transition: ContainedViewLayoutTransition
        ) {
            if self.isAnimatingOut || self.delayLayoutUpdate {
                return
            }

            self.validLayout = layout
            self.theme = theme

            let presentationStateTransition = self.currentPresentationStateTransition
            self.currentPresentationStateTransition = .none

            self.presentationNode.update(
                theme: theme,
                layout: layout,
                transition: transition,
                stateTransition: presentationStateTransition
            )
        }
    }

    private weak var controller: ContextControllerImpl?

    private let backgroundNode: NavigationBackgroundNode

    var sources: [Source] = []
    var activeIndex: Int = 0

    private var theme: ContextMenuTheme?
    private var validLayout: ContainerViewLayout?

    let ready = Promise<Bool>()

    var activeSource: Source? {
        if self.activeIndex >= self.sources.count {
            return nil
        }
        return self.sources[self.activeIndex]
    }

    var overlayWantsToBeBelowKeyboard: Bool {
        return self.activeSource?.presentationNode.wantsDisplayBelowKeyboard() ?? false
    }

    init(controller: ContextControllerImpl, configuration: ContextController.Configuration) {
        self.controller = controller

        self.backgroundNode = NavigationBackgroundNode(color: .clear, enableBlur: false)

        super.init()

        self.addSubnode(self.backgroundNode)

        // This is what catches a tap outside the menu contents, which is what dismisses the menu. A layer
        // that renders nothing at all does not receive those taps: for menus with no full-screen background
        // the colour below is `.clear`, and because NavigationBackgroundNode is constructed with `.clear`
        // too, its `updateColor` early-returns and never even assigns a background colour, so the layer has
        // neither a background nor contents.
        //
        // The filter is not in `-hitTest:` — that returns the view either way, verified on iOS 27 for a nil
        // background, `.clear`, and alpha 0.0001, in both the app window and the keyboard window. It is in
        // touch delivery, against what the layer actually renders. Giving the layer fully transparent
        // contents is enough to make it participate, and unlike a near-zero background alpha (which worked
        // at 0.0004 but not at 0.0001) it does not depend on an undocumented opacity threshold.
        //
        // Invisible, and harmless for the dim/blur cases: CALayer paints `backgroundColor` behind `contents`.
        self.backgroundNode.layer.contents = transparentHitTestImage.cgImage

        for i in 0 ..< configuration.sources.count {
            let source = configuration.sources[i]

            let mappedSource = Source(
                controller: controller,
                id: source.id,
                title: source.title,
                source: source.source,
                items: source.items
            )
            self.sources.append(mappedSource)
            self.addSubnode(mappedSource.presentationNode)

            if source.id == configuration.initialId {
                self.activeIndex = i
            }
        }

        self.ready.set(self.sources[self.activeIndex].ready.get())
    }

    func animateIn() {
        self.backgroundNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)

        for source in self.sources {
            source.animateIn()
        }
    }

    func animateOut(result: ContextMenuActionResult, completion: @escaping () -> Void) {
        let duration: Double = 0.2

        self.backgroundNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: duration, removeOnCompletion: false)

        for source in self.sources {
            if source !== self.activeSource {
                source.animateOut(result: result, completion: {})
            }
        }

        if let activeSource = self.activeSource {
            activeSource.animateOut(result: result, completion: completion)
        } else {
            completion()
        }
    }

    func highlightGestureMoved(location: CGPoint, hover: Bool) {
        if self.activeIndex >= self.sources.count {
            return
        }
        self.sources[self.activeIndex].presentationNode.highlightGestureMoved(location: location, hover: hover)
    }

    func highlightGestureFinished(performAction: Bool) {
        if self.activeIndex >= self.sources.count {
            return
        }
        self.sources[self.activeIndex].presentationNode.highlightGestureFinished(performAction: performAction)
    }

    func performHighlightedAction() {
        self.activeSource?.presentationNode.highlightGestureFinished(performAction: true)
    }

    func decreaseHighlightedIndex() {
        self.activeSource?.presentationNode.decreaseHighlightedIndex()
    }

    func increaseHighlightedIndex() {
        self.activeSource?.presentationNode.increaseHighlightedIndex()
    }

    func setItems(items: Signal<ContextController.Items, NoError>, animated: Bool) {
        if let activeSource = self.activeSource {
            activeSource.setItems(items: items, animated: animated)
        }
    }

    func pushItems(items: Signal<ContextController.Items, NoError>) {
        if let activeSource = self.activeSource {
            activeSource.pushItems(items: items)
        }
    }

    func popItems() {
        if let activeSource = self.activeSource {
            activeSource.popItems()
        }
    }

    private func update(transition: ContainedViewLayoutTransition) {
        if let theme = self.theme, let validLayout = self.validLayout {
            self.update(theme: theme, layout: validLayout, transition: transition)
        }
    }

    func update(
        theme: ContextMenuTheme,
        layout: ContainerViewLayout,
        transition: ContainedViewLayoutTransition
    ) {
        self.theme = theme
        self.validLayout = layout

        let childLayout = layout

        if let activeSource = self.activeSource {
            switch activeSource.source {
            case .reference:
                self.backgroundNode.updateColor(
                    color: .clear,
                    enableBlur: false,
                    forceKeepBlur: false,
                    transition: .immediate
                )
            }
        }

        transition.updateFrame(node: self.backgroundNode, frame: CGRect(origin: CGPoint(), size: layout.size), beginWithCurrentState: true)
        self.backgroundNode.update(size: layout.size, transition: transition)

        for i in 0 ..< self.sources.count {
            var itemFrame = CGRect(origin: CGPoint(), size: childLayout.size)
            itemFrame.origin.x += CGFloat(i - self.activeIndex) * childLayout.size.width

            let itemTransition = transition
            itemTransition.updateFrame(node: self.sources[i].presentationNode, frame: itemFrame)
            self.sources[i].update(
                theme: theme,
                layout: childLayout,
                transition: itemTransition
            )
        }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let activeSource = self.activeSource else {
            return nil
        }
        return activeSource.presentationNode.view.hitTest(point, with: event)
    }
}
