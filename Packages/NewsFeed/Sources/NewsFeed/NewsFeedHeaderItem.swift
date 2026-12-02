import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit

/// The feed's first row: empty room for the search field, which `NewsFeedNode` lays over it (the field
/// isn't part of the row so it can leave the list for the top of the screen when the search opens).
final class NewsFeedHeaderItem: ListViewItem {
    let height: CGFloat

    init(height: CGFloat) {
        self.height = height
    }

    var neighborDescriptor: AnyEquatable {
        return .noNeighborInfluence
    }

    var approximateHeight: CGFloat {
        return self.height
    }

    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        Queue.mainQueue().async {
            let node = NewsFeedHeaderItemNode()
            let layout = ListViewItemNodeLayout(contentSize: CGSize(width: params.width, height: self.height), insets: UIEdgeInsets())
            node.contentSize = layout.contentSize
            node.insets = layout.insets
            completion(node, {
                return (nil, { _ in })
            })
        }
    }

    func updateNode(async: @escaping (@escaping () -> Void) -> Void, node: @escaping () -> ListViewItemNode, params: ListViewItemLayoutParams, neighbors: ListViewItemNeighbors, animation: ListViewItemUpdateAnimation, completion: @escaping (ListViewItemNodeLayout, @escaping (ListViewItemApply) -> Void) -> Void) {
        Queue.mainQueue().async {
            completion(ListViewItemNodeLayout(contentSize: CGSize(width: params.width, height: self.height), insets: UIEdgeInsets()), { _ in })
        }
    }
}

final class NewsFeedHeaderItemNode: ListViewItemNode {
    init() {
        super.init(layerBacked: false)
    }
}
