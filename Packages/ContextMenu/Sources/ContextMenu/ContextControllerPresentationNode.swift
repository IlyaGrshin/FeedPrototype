// Ported from Telegram-iOS submodules/TelegramUI/Components/ContextControllerImpl/Sources/
// ContextControllerPresentationNode.swift (commit in VENDORED). Stripped: the reaction hooks.
import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit

enum ContextControllerPresentationNodeStateTransition {
    case animateIn
    case animateOut(result: ContextMenuActionResult, completion: () -> Void)
}

protocol ContextControllerPresentationNode: ASDisplayNode {
    var ready: Signal<Bool, NoError> { get }

    func replaceItems(items: ContextController.Items, animated: Bool?)
    func pushItems(items: ContextController.Items)
    func popItems()
    func wantsDisplayBelowKeyboard() -> Bool

    func update(
        theme: ContextMenuTheme,
        layout: ContainerViewLayout,
        transition: ContainedViewLayoutTransition,
        stateTransition: ContextControllerPresentationNodeStateTransition?
    )

    func highlightGestureMoved(location: CGPoint, hover: Bool)
    func highlightGestureFinished(performAction: Bool)

    func decreaseHighlightedIndex()
    func increaseHighlightedIndex()
}
