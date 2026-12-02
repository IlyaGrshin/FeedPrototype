import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit

/// What a post can ask the feed to do.
public final class NewsFeedInteraction {
    let toggleText: (String) -> Void
    let openPost: (NewsFeedPost) -> Void
    /// A `$TICKER` in a post's text was tapped (with the "$").
    let openCashtag: (String) -> Void

    public init(toggleText: @escaping (String) -> Void, openPost: @escaping (NewsFeedPost) -> Void, openCashtag: @escaping (String) -> Void = { _ in }) {
        self.toggleText = toggleText
        self.openPost = openPost
        self.openCashtag = openCashtag
    }
}

/// One post of the feed, in either layout. Both layouts are laid out every time, so switching the mode
/// is a plain item update: `ListView` animates the rows' heights and the node moves every element from
/// its place in one layout to its place in the other (Telegram's way of animating an item update).
final class NewsFeedItem: ListViewItem {
    let post: NewsFeedPost
    let mode: NewsFeedMode
    let isTextExpanded: Bool
    /// The first post has no separator above it (the search field is there).
    let hasTopSeparator: Bool
    let interaction: NewsFeedInteraction

    init(post: NewsFeedPost, mode: NewsFeedMode, isTextExpanded: Bool, hasTopSeparator: Bool, interaction: NewsFeedInteraction) {
        self.post = post
        self.mode = mode
        self.isTextExpanded = isTextExpanded
        self.hasTopSeparator = hasTopSeparator
        self.interaction = interaction
    }

    var neighborDescriptor: AnyEquatable {
        return .noNeighborInfluence
    }

    var approximateHeight: CGFloat {
        switch self.mode {
        case .compact:
            return 98.0
        case .expanded:
            return 420.0
        }
    }

    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        async {
            let node = NewsFeedItemNode()
            let (layout, apply) = node.asyncLayout()(self, params)

            node.contentSize = layout.contentSize
            node.insets = layout.insets

            Queue.mainQueue().async {
                completion(node, {
                    return (nil, { _ in apply(.None) })
                })
            }
        }
    }

    func updateNode(async: @escaping (@escaping () -> Void) -> Void, node: @escaping () -> ListViewItemNode, params: ListViewItemLayoutParams, neighbors: ListViewItemNeighbors, animation: ListViewItemUpdateAnimation, completion: @escaping (ListViewItemNodeLayout, @escaping (ListViewItemApply) -> Void) -> Void) {
        Queue.mainQueue().async {
            guard let nodeValue = node() as? NewsFeedItemNode else {
                assertionFailure()
                return
            }
            let makeLayout = nodeValue.asyncLayout()
            async {
                let (layout, apply) = makeLayout(self, params)
                Queue.mainQueue().async {
                    completion(layout, { _ in
                        apply(animation)
                    })
                }
            }
        }
    }
}

/// A layer showing an image scaled to fill its bounds: unlike `ASImageNode`, which redraws the image
/// for its new size, the layer's contents gravity keeps it correctly cropped through a frame animation,
/// which the thumbnail ↔ full-width photo morph relies on.
/// A bundled photo drawn to cover the arguments' bounding size, uncropped (its layer crops it).
private func photoSignal(name: String) -> Signal<(TransformImageArguments) -> DrawingContext?, NoError> {
    return .single({ arguments in
        guard let image = UIImage(named: name)?.cgImage else {
            return nil
        }
        let imageSize = CGSize(width: image.width, height: image.height)
        let bounding = arguments.boundingSize
        let scale = max(bounding.width / imageSize.width, bounding.height / imageSize.height)
        let size = CGSize(width: ceil(imageSize.width * scale), height: ceil(imageSize.height * scale))
        guard let context = DrawingContext(size: size, scale: arguments.scale ?? 0.0, opaque: true, clear: false) else {
            return nil
        }
        context.withFlippedContext { c in
            c.interpolationQuality = .high
            c.draw(image, in: CGRect(origin: .zero, size: size))
        }
        return context
    })
}

private func makeImageNode() -> ASDisplayNode {
    let node = ASDisplayNode()
    node.isLayerBacked = true
    node.contentMode = .scaleAspectFill
    node.clipsToBounds = true
    node.backgroundColor = NewsFeedTheme.mediaPlaceholder
    return node
}

/// Top-left contents: a text growing with an animated frame (the expanded text after "Show more") stays
/// pinned to its first line. `.left` centers the contents vertically, so the new, taller text drawn at once
/// sat centered in the still-short frame and jumped up before settling.
private func makeTextNode() -> TextNode {
    let node = TextNode()
    node.isUserInteractionEnabled = false
    node.displaysAsynchronously = false
    node.contentMode = .topLeft
    node.contentsScale = UIScreen.main.scale
    return node
}

final class NewsFeedItemNode: ListViewItemNode {
    private let separatorNode: ASDisplayNode
    private let avatarNode: ASDisplayNode

    // Compact: the name, its badge and the date on the first line, the gray text under them.
    private let compactTitleNode: TextNode
    private let compactBadgeNode: ASImageNode
    private let compactDateNode: TextNode
    private let compactTextNode: TextNode

    // Expanded: the colored name with its badge, the views and date on the right, the text and "Show more".
    private let expandedTitleNode: TextNode
    private let expandedBadgeNode: ASImageNode
    private let viewsIconNode: ASImageNode
    private let viewsNode: TextNode
    private let expandedDateNode: TextNode
    private let chevronNode: ASImageNode
    private let expandedTextNode: TextNode
    private let showMoreNode: TextNode

    // The link preview's block (expanded only; its image is the gallery's photo).
    private let linkBackgroundNode: ASDisplayNode
    private let linkBarNode: ASDisplayNode
    private let linkSiteNode: TextNode
    private let linkTitleNode: TextNode
    private let linkTextNode: TextNode

    /// The photos: the compact row's thumbnail, the expanded post's album scrolling sideways (or the
    /// link preview's image). One scroll view in both layouts, so the first photo just changes frame.
    private let galleryNode: ASDisplayNode
    private var photoNodes: [TransformImageNode] = []

    private var item: NewsFeedItem?
    /// The avatar's frame in the expanded layout before sticking, and how far down it can stick.
    private var expandedAvatarFrame = CGRect()
    private var expandedAvatarMaxY: CGFloat = 0.0
    /// Where the visible area starts, in the node's coordinates (`NewsFeedNode` keeps it current).
    private var visibleTop: CGFloat = -.greatestFiniteMagnitude
    private var showMoreFrame: CGRect?

    init() {
        self.separatorNode = ASDisplayNode()
        self.separatorNode.isLayerBacked = true
        self.separatorNode.backgroundColor = NewsFeedTheme.separator

        self.avatarNode = makeImageNode()
        self.avatarNode.backgroundColor = nil

        self.compactTitleNode = makeTextNode()
        self.compactBadgeNode = ASImageNode()
        self.compactDateNode = makeTextNode()
        self.compactTextNode = makeTextNode()

        self.expandedTitleNode = makeTextNode()
        self.expandedBadgeNode = ASImageNode()
        self.viewsIconNode = ASImageNode()
        self.viewsNode = makeTextNode()
        self.expandedDateNode = makeTextNode()
        self.chevronNode = ASImageNode()
        self.expandedTextNode = makeTextNode()
        // "Show more" grows the frame with an animation: clipped, the rest of the text is revealed by it, as if
        // scrolling into view, instead of appearing at once over the media still moving down.
        self.expandedTextNode.clipsToBounds = true
        self.showMoreNode = makeTextNode()

        self.linkBackgroundNode = ASDisplayNode()
        self.linkBackgroundNode.clipsToBounds = true
        self.linkBackgroundNode.cornerRadius = NewsFeedTheme.Expanded.linkCornerRadius
        self.linkBackgroundNode.isUserInteractionEnabled = false
        self.linkBarNode = ASDisplayNode()
        self.linkBarNode.isLayerBacked = true
        self.linkSiteNode = makeTextNode()
        self.linkTitleNode = makeTextNode()
        self.linkTextNode = makeTextNode()

        self.galleryNode = ASDisplayNode(viewBlock: {
            let scrollView = UIScrollView()
            scrollView.showsHorizontalScrollIndicator = false
            scrollView.showsVerticalScrollIndicator = false
            scrollView.alwaysBounceHorizontal = false
            scrollView.decelerationRate = .fast
            scrollView.clipsToBounds = true
            scrollView.contentInsetAdjustmentBehavior = .never
            return scrollView
        })

        super.init(layerBacked: false)

        for node in [self.compactBadgeNode, self.expandedBadgeNode, self.viewsIconNode, self.chevronNode] {
            node.isLayerBacked = true
            node.displaysAsynchronously = false
            node.displayWithoutProcessing = true
        }
        self.compactBadgeNode.image = NewsFeedImages.verified(size: 16.0)
        self.expandedBadgeNode.image = NewsFeedImages.verified(size: 15.0)
        self.viewsIconNode.image = NewsFeedImages.views
        self.chevronNode.image = NewsFeedImages.chevron

        self.addSubnode(self.separatorNode)
        self.linkBackgroundNode.addSubnode(self.linkBarNode)
        self.linkBackgroundNode.addSubnode(self.linkSiteNode)
        self.linkBackgroundNode.addSubnode(self.linkTitleNode)
        self.linkBackgroundNode.addSubnode(self.linkTextNode)
        self.addSubnode(self.linkBackgroundNode)
        self.addSubnode(self.galleryNode)
        for node in [self.compactTitleNode, self.compactBadgeNode, self.compactDateNode, self.compactTextNode,
                     self.expandedTitleNode, self.expandedBadgeNode, self.viewsIconNode, self.viewsNode,
                     self.expandedDateNode, self.chevronNode, self.expandedTextNode, self.showMoreNode] {
            self.addSubnode(node)
        }
        // Above the text: a stuck avatar slides over nothing else, but it must not hide under the media.
        self.addSubnode(self.avatarNode)
    }

    override func didLoad() {
        super.didLoad()

        let recognizer = UITapGestureRecognizer(target: self, action: #selector(self.tapGesture(_:)))
        self.view.addGestureRecognizer(recognizer)
    }

    @objc private func tapGesture(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended, let item = self.item else {
            return
        }
        let location = recognizer.location(in: self.view)
        // A cashtag in the expanded text (the compact row's text is plain).
        if item.mode == .expanded, let (cashtag, range) = cashtagAt(location, in: self.expandedTextNode) {
            self.flashHighlight(range: range, in: self.expandedTextNode)
            item.interaction.openCashtag(cashtag)
            return
        }
        // "Show more" and the truncated text it stands for.
        if item.mode == .expanded, let showMoreFrame = self.showMoreFrame {
            let textArea = self.expandedTextNode.frame.union(showMoreFrame).insetBy(dx: 0.0, dy: -4.0)
            if textArea.contains(location) {
                item.interaction.toggleText(item.post.id)
                return
            }
        }
        item.interaction.openPost(item.post)
    }

    var postId: String? {
        return self.item?.post.id
    }

    /// The tapped link's rects in a light tint of the link color, fading out as the search opens (Telegram's
    /// `TextLinkHighlightingNode`, but after the tap: the row's recognizer only sees it end).
    private func flashHighlight(range: NSRange, in textNode: TextNode) {
        guard let rects = textNode.cachedLayout?.rangeRects(in: range)?.rects, !rects.isEmpty else {
            return
        }
        for rect in rects {
            let highlight = ASDisplayNode()
            highlight.isLayerBacked = true
            highlight.backgroundColor = NewsFeedTheme.link.withAlphaComponent(0.18)
            highlight.cornerRadius = 4.0
            highlight.frame = rect.offsetBy(dx: textNode.frame.minX, dy: textNode.frame.minY).insetBy(dx: -2.0, dy: -1.0)
            self.insertSubnode(highlight, belowSubnode: textNode)
            highlight.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.5, delay: 0.25, removeOnCompletion: false, completion: { [weak highlight] _ in
                highlight?.removeFromSupernode()
            })
        }
    }

    /// The post's text frame while it's expanded past "Show more" (for the floating "Show less").
    var expandedTextTarget: (id: String, textFrame: CGRect)? {
        guard let item = self.item, item.mode == .expanded, item.isTextExpanded else {
            return nil
        }
        return (item.post.id, self.expandedTextNode.frame)
    }

    /// `NewsFeedNode` reports where the list's visible area starts after every scroll: the expanded
    /// avatar sticks there (under the navigation bar) until the end of its post pushes it up.
    func updateVisibleTop(_ visibleTop: CGFloat, transition: ContainedViewLayoutTransition) {
        self.visibleTop = visibleTop
        guard let item = self.item, item.mode == .expanded else {
            return
        }
        transition.updateFrame(node: self.avatarNode, frame: self.stickyAvatarFrame())
    }

    private func stickyAvatarFrame() -> CGRect {
        var frame = self.expandedAvatarFrame
        let stuckY = self.visibleTop + NewsFeedTheme.Expanded.avatarTop
        frame.origin.y = max(frame.minY, min(stuckY, self.expandedAvatarMaxY - frame.height))
        return frame
    }

    func asyncLayout() -> (_ item: NewsFeedItem, _ params: ListViewItemLayoutParams) -> (ListViewItemNodeLayout, (ListViewItemUpdateAnimation) -> Void) {
        let makeCompactTitleLayout = TextNode.asyncLayout(self.compactTitleNode)
        let makeCompactDateLayout = TextNode.asyncLayout(self.compactDateNode)
        let makeCompactTextLayout = TextNode.asyncLayout(self.compactTextNode)
        let makeExpandedTitleLayout = TextNode.asyncLayout(self.expandedTitleNode)
        let makeViewsLayout = TextNode.asyncLayout(self.viewsNode)
        let makeExpandedDateLayout = TextNode.asyncLayout(self.expandedDateNode)
        let makeExpandedTextLayout = TextNode.asyncLayout(self.expandedTextNode)
        let makeShowMoreLayout = TextNode.asyncLayout(self.showMoreNode)
        let makeLinkSiteLayout = TextNode.asyncLayout(self.linkSiteNode)
        let makeLinkTitleLayout = TextNode.asyncLayout(self.linkTitleNode)
        let makeLinkTextLayout = TextNode.asyncLayout(self.linkTextNode)
        let previousItem = self.item

        return { [weak self] item, params in
            typealias C = NewsFeedTheme.Compact
            typealias E = NewsFeedTheme.Expanded
            let post = item.post
            let width = params.width
            let nameColor = UIColor(rgb: post.channel.nameColor)
            let maxTextSize = CGSize(width: width, height: .greatestFiniteMagnitude)

            // MARK: Compact layout

            let hasThumbnail = post.thumbnail != nil
            let thumbnailFrame = CGRect(x: width - C.sideInset - C.thumbnailSize, y: C.thumbnailInset, width: C.thumbnailSize, height: C.thumbnailSize)
            let compactColumnRight = hasThumbnail ? thumbnailFrame.minX - C.thumbnailSpacing : width - C.sideInset
            let compactNameX = C.sideInset + C.avatarSize + C.spacing

            let (compactDateLayout, compactDateApply) = makeCompactDateLayout(TextNodeLayoutArguments(
                attributedString: NSAttributedString(string: post.date, font: C.dateFont, textColor: NewsFeedTheme.secondaryText),
                maximumNumberOfLines: 1, truncationType: .end, constrainedSize: maxTextSize))
            let compactBadgeWidth: CGFloat = post.channel.isVerified ? 16.0 + C.spacing : 0.0
            let (compactTitleLayout, compactTitleApply) = makeCompactTitleLayout(TextNodeLayoutArguments(
                attributedString: NSAttributedString(string: post.channel.title, font: C.titleFont, textColor: NewsFeedTheme.primaryText),
                maximumNumberOfLines: 1, truncationType: .end,
                constrainedSize: CGSize(width: max(1.0, compactColumnRight - compactNameX - compactBadgeWidth - C.spacing - compactDateLayout.size.width), height: .greatestFiniteMagnitude)))
            let (compactTextLayout, compactTextApply) = makeCompactTextLayout(TextNodeLayoutArguments(
                attributedString: compactText(post),
                maximumNumberOfLines: C.textLines, truncationType: .end,
                constrainedSize: CGSize(width: compactColumnRight - C.sideInset, height: .greatestFiniteMagnitude),
                lineSpacing: 0.12))

            // The name line's text sits 10pt down (its cap height 13.67pt from the separator), the text 29.67pt.
            let compactTitleFrame = CGRect(origin: CGPoint(x: compactNameX, y: 10.0), size: compactTitleLayout.size)
            let compactBadgeFrame = CGRect(x: compactTitleFrame.maxX + C.spacing, y: compactTitleFrame.midY - 8.0, width: 16.0, height: 16.0)
            let compactDateFrame = CGRect(
                origin: CGPoint(x: (post.channel.isVerified ? compactBadgeFrame.maxX : compactTitleFrame.maxX) + C.spacing, y: compactTitleFrame.minY + floorToScreenPixels((compactTitleLayout.size.height - compactDateLayout.size.height) / 2.0) + 0.5),
                size: compactDateLayout.size)
            let compactAvatarFrame = CGRect(x: C.sideInset, y: C.avatarTop, width: C.avatarSize, height: C.avatarSize)
            let compactTextFrame = CGRect(origin: CGPoint(x: C.sideInset, y: 29.66), size: compactTextLayout.size)
            var compactHeight = ceil(compactTextFrame.maxY + 8.5)
            if hasThumbnail {
                compactHeight = max(compactHeight, thumbnailFrame.maxY + C.thumbnailInset)
            }

            // MARK: Expanded layout

            let contentRight = width - E.rightInset
            let contentWidth = contentRight - E.contentLeft
            let (viewsLayout, viewsApply) = makeViewsLayout(TextNodeLayoutArguments(
                attributedString: NSAttributedString(string: post.views, font: E.metaFont, textColor: NewsFeedTheme.secondaryText),
                maximumNumberOfLines: 1, truncationType: .end, constrainedSize: maxTextSize))
            let (expandedDateLayout, expandedDateApply) = makeExpandedDateLayout(TextNodeLayoutArguments(
                attributedString: NSAttributedString(string: post.date, font: E.metaFont, textColor: NewsFeedTheme.secondaryText),
                maximumNumberOfLines: 1, truncationType: .end, constrainedSize: maxTextSize))

            // Right to left: the chevron at the column's edge, the date 8pt before it, the views 8pt before that.
            let titleY: CGFloat = 7.0
            let chevronSize = NewsFeedImages.chevron?.size ?? CGSize(width: 6.0, height: 10.0)
            let viewsIconSize = NewsFeedImages.views?.size ?? CGSize(width: 16.0, height: 10.0)
            let (expandedTitleLayout, expandedTitleApply) = makeExpandedTitleLayout(TextNodeLayoutArguments(
                attributedString: NSAttributedString(string: post.channel.title, font: E.titleFont, textColor: nameColor),
                maximumNumberOfLines: 1, truncationType: .end, constrainedSize: maxTextSize))
            let lineMidY = titleY + expandedTitleLayout.size.height / 2.0
            let chevronFrame = CGRect(x: contentRight - chevronSize.width, y: floorToScreenPixels(lineMidY - chevronSize.height / 2.0), width: chevronSize.width, height: chevronSize.height)
            let expandedDateFrame = CGRect(origin: CGPoint(x: chevronFrame.minX - 8.0 - expandedDateLayout.size.width, y: floorToScreenPixels(lineMidY - expandedDateLayout.size.height / 2.0)), size: expandedDateLayout.size)
            let viewsFrame = CGRect(origin: CGPoint(x: expandedDateFrame.minX - 8.0 - viewsLayout.size.width, y: expandedDateFrame.minY), size: viewsLayout.size)
            let viewsIconFrame = CGRect(x: viewsFrame.minX - 3.0 - viewsIconSize.width, y: floorToScreenPixels(lineMidY - viewsIconSize.height / 2.0), width: viewsIconSize.width, height: viewsIconSize.height)

            let expandedBadgeWidth: CGFloat = post.channel.isVerified ? 15.0 + 4.0 : 0.0
            let expandedTitleMaxWidth = viewsIconFrame.minX - 8.0 - E.contentLeft - expandedBadgeWidth
            let (expandedTitleFitted, expandedTitleFittedApply) = makeExpandedTitleLayout(TextNodeLayoutArguments(
                attributedString: NSAttributedString(string: post.channel.title, font: E.titleFont, textColor: nameColor),
                maximumNumberOfLines: 1, truncationType: .end, constrainedSize: CGSize(width: max(1.0, expandedTitleMaxWidth), height: .greatestFiniteMagnitude)))
            _ = expandedTitleApply
            let expandedTitleFrame = CGRect(origin: CGPoint(x: E.contentLeft, y: titleY), size: expandedTitleFitted.size)
            let expandedBadgeFrame = CGRect(x: expandedTitleFrame.maxX + 4.0, y: floorToScreenPixels(lineMidY - 7.5), width: 15.0, height: 15.0)

            // Cut at nine lines; if the cut lands on the empty line between paragraphs, the "…" would stand alone
            // on it, so cut a line earlier, after the paragraph.
            let expandedString = expandedText(post)
            func layoutExpandedText(lines: Int) -> (TextNodeLayout, () -> TextNode) {
                return makeExpandedTextLayout(TextNodeLayoutArguments(
                    attributedString: expandedString,
                    maximumNumberOfLines: lines, truncationType: .end,
                    constrainedSize: CGSize(width: contentWidth, height: .greatestFiniteMagnitude)))
            }
            var (expandedTextLayout, expandedTextApply) = layoutExpandedText(lines: item.isTextExpanded ? 0 : E.textLines)
            if !item.isTextExpanded, expandedTextLayout.truncated, let lastLine = expandedTextLayout.linesRects().last, lastLine.width < 24.0 {
                (expandedTextLayout, expandedTextApply) = layoutExpandedText(lines: E.textLines - 1)
            }
            let expandedTextFrame = CGRect(origin: CGPoint(x: E.contentLeft, y: 28.0), size: expandedTextLayout.size)
            var expandedY = expandedTextFrame.maxY

            let (showMoreLayout, showMoreApply) = makeShowMoreLayout(TextNodeLayoutArguments(
                attributedString: NSAttributedString(string: "Show more", font: E.textFont, textColor: NewsFeedTheme.link),
                maximumNumberOfLines: 1, truncationType: .end, constrainedSize: maxTextSize))
            let showsShowMore = expandedTextLayout.truncated
            let showMoreFrame = CGRect(origin: CGPoint(x: E.contentLeft, y: expandedY + 2.0), size: showMoreLayout.size)
            if showsShowMore {
                expandedY = showMoreFrame.maxY
            }

            // The media: an album full width (its photos sideways, the gallery running between the screen's
            // edges), or the link preview's block with the image at its bottom.
            var photos: [String] = []
            var galleryFrame = CGRect()
            var photoFrames: [CGRect] = []
            var linkBackgroundFrame = CGRect()
            var linkSiteFrame = CGRect(), linkTitleFrame = CGRect(), linkTextFrame = CGRect()
            var linkApplies: [() -> TextNode] = []
            let mediaTop = expandedY + 6.5
            switch post.media {
            case let .photos(names):
                photos = names
                // Edge to edge: the photos start in the text column, but swiped sideways they run to the screen's
                // left edge rather than being cut at the column (and peek in at the right edge, as at rest).
                galleryFrame = CGRect(x: 0.0, y: mediaTop, width: width, height: E.mediaHeight)
                for index in 0 ..< names.count {
                    photoFrames.append(CGRect(x: E.contentLeft + CGFloat(index) * (contentWidth + E.albumSpacing), y: 0.0, width: contentWidth, height: E.mediaHeight))
                }
                expandedY = galleryFrame.maxY
            case let .link(link):
                let blockWidth = contentWidth - E.linkWidthReduction
                let innerLeft = E.linkBarWidth + E.linkInset + 1.0
                let innerWidth = blockWidth - innerLeft - E.linkInset
                let innerSize = CGSize(width: innerWidth, height: .greatestFiniteMagnitude)
                let (siteLayout, siteApply) = makeLinkSiteLayout(TextNodeLayoutArguments(
                    attributedString: NSAttributedString(string: link.site, font: E.linkBoldFont, textColor: nameColor),
                    maximumNumberOfLines: 1, truncationType: .end, constrainedSize: innerSize, lineSpacing: 0.0))
                let (titleLayout, titleApply) = makeLinkTitleLayout(TextNodeLayoutArguments(
                    attributedString: NSAttributedString(string: link.title, font: E.linkBoldFont, textColor: NewsFeedTheme.primaryText),
                    maximumNumberOfLines: 2, truncationType: .end, constrainedSize: innerSize, lineSpacing: 0.0))
                let (textLayout, textApply) = makeLinkTextLayout(TextNodeLayoutArguments(
                    attributedString: NSAttributedString(string: link.text, font: E.linkFont, textColor: NewsFeedTheme.primaryText),
                    maximumNumberOfLines: 4, truncationType: .end, constrainedSize: innerSize, lineSpacing: 0.0))
                linkApplies = [siteApply, titleApply, textApply]
                linkSiteFrame = CGRect(origin: CGPoint(x: innerLeft, y: 5.0), size: siteLayout.size)
                linkTitleFrame = CGRect(origin: CGPoint(x: innerLeft, y: linkSiteFrame.maxY), size: titleLayout.size)
                linkTextFrame = CGRect(origin: CGPoint(x: innerLeft, y: linkTitleFrame.maxY), size: textLayout.size)
                var blockHeight = linkTextFrame.maxY + E.linkInset
                if let image = link.image {
                    photos = [image]
                    let imageFrame = CGRect(x: E.contentLeft + innerLeft, y: mediaTop + blockHeight + 2.0, width: innerWidth, height: E.linkImageHeight)
                    galleryFrame = imageFrame
                    photoFrames = [CGRect(origin: .zero, size: imageFrame.size)]
                    blockHeight = imageFrame.maxY - mediaTop + E.linkInset
                }
                linkBackgroundFrame = CGRect(x: E.contentLeft, y: mediaTop, width: blockWidth, height: blockHeight)
                expandedY = linkBackgroundFrame.maxY
            case .none:
                break
            }
            let expandedHeight = ceil(expandedY + (post.media == nil ? 12.0 : 7.67))
            let expandedAvatarFrame = CGRect(x: E.avatarLeft, y: E.avatarTop, width: E.avatarSize, height: E.avatarSize)

            let isExpanded = item.mode == .expanded
            let height = isExpanded ? expandedHeight : compactHeight
            let layout = ListViewItemNodeLayout(contentSize: CGSize(width: width, height: height), insets: UIEdgeInsets())

            return (layout, { animation in
                guard let strongSelf = self else {
                    return
                }
                strongSelf.item = item
                let transition: ContainedViewLayoutTransition = animation.transition
                let modeChanged = previousItem != nil && previousItem?.mode != item.mode
                let postChanged = previousItem?.post != item.post

                _ = compactTitleApply()
                _ = compactDateApply()
                _ = compactTextApply()
                _ = expandedTitleFittedApply()
                _ = viewsApply()
                _ = expandedDateApply()
                _ = expandedTextApply()
                _ = showMoreApply()
                for apply in linkApplies {
                    _ = apply()
                }

                strongSelf.expandedAvatarFrame = expandedAvatarFrame
                strongSelf.expandedAvatarMaxY = expandedHeight - (post.media == nil ? 12.0 : 7.67)
                strongSelf.showMoreFrame = showsShowMore ? showMoreFrame : nil

                if postChanged {
                    strongSelf.avatarNode.contents = NewsFeedImages.avatar(post.channel)?.cgImage
                    strongSelf.avatarNode.layer.minificationFilter = .trilinear
                    strongSelf.linkBarNode.backgroundColor = nameColor
                    strongSelf.linkBackgroundNode.backgroundColor = nameColor.withAlphaComponent(0.1)
                    strongSelf.updatePhotos(photos, largestSizes: photos.indices.map { index in
                        index < photoFrames.count ? photoFrames[index].size : thumbnailFrame.size
                    })
                }

                // Every element of the layout that isn't shown sits where its counterpart in the shown one is
                // (the compact name under the expanded name, the compact text under the expanded text, …),
                // transparent, so a mode switch moves each pair along the same path while one fades into the
                // other.
                func place(_ node: ASDisplayNode, _ frame: CGRect, shown: Bool) {
                    transition.updateFrame(node: node, frame: frame)
                    transition.updateAlpha(node: node, alpha: shown ? 1.0 : 0.0)
                }
                func moved(_ frame: CGRect, to origin: CGPoint) -> CGRect {
                    return CGRect(origin: origin, size: frame.size)
                }

                strongSelf.separatorNode.isHidden = !item.hasTopSeparator
                let separatorX = isExpanded ? E.contentLeft : C.sideInset
                transition.updateFrame(node: strongSelf.separatorNode, frame: CGRect(x: separatorX, y: 0.0, width: width - separatorX - C.sideInset, height: UIScreenPixel))

                let avatarFrame = isExpanded ? strongSelf.stickyAvatarFrame() : compactAvatarFrame
                transition.updateFrame(node: strongSelf.avatarNode, frame: avatarFrame)
                transition.updateCornerRadius(node: strongSelf.avatarNode, cornerRadius: avatarFrame.width / 2.0)

                if isExpanded {
                    place(strongSelf.compactTitleNode, moved(compactTitleFrame, to: expandedTitleFrame.origin), shown: false)
                    place(strongSelf.expandedTitleNode, expandedTitleFrame, shown: true)
                    place(strongSelf.compactBadgeNode, moved(compactBadgeFrame, to: expandedBadgeFrame.origin), shown: false)
                    place(strongSelf.expandedBadgeNode, expandedBadgeFrame, shown: post.channel.isVerified)
                    place(strongSelf.compactDateNode, moved(compactDateFrame, to: expandedDateFrame.origin), shown: false)
                    place(strongSelf.expandedDateNode, expandedDateFrame, shown: true)
                    place(strongSelf.compactTextNode, moved(compactTextFrame, to: expandedTextFrame.origin), shown: false)
                    place(strongSelf.expandedTextNode, expandedTextFrame, shown: true)
                } else {
                    place(strongSelf.compactTitleNode, compactTitleFrame, shown: true)
                    place(strongSelf.expandedTitleNode, moved(expandedTitleFrame, to: compactTitleFrame.origin), shown: false)
                    place(strongSelf.compactBadgeNode, compactBadgeFrame, shown: post.channel.isVerified)
                    place(strongSelf.expandedBadgeNode, moved(expandedBadgeFrame, to: compactBadgeFrame.origin), shown: false)
                    place(strongSelf.compactDateNode, compactDateFrame, shown: true)
                    place(strongSelf.expandedDateNode, moved(expandedDateFrame, to: compactDateFrame.origin), shown: false)
                    place(strongSelf.compactTextNode, compactTextFrame, shown: true)
                    place(strongSelf.expandedTextNode, moved(expandedTextFrame, to: compactTextFrame.origin), shown: false)
                }
                // The views (expanded only) ride with the date, which flies between the compact name line and the
                // expanded line's right end: faded where they were, the date crossed them on its way.
                func besideDate(_ frame: CGRect) -> CGRect {
                    if isExpanded {
                        return frame
                    }
                    return moved(frame, to: CGPoint(
                        x: compactDateFrame.minX + frame.minX - expandedDateFrame.minX,
                        y: compactDateFrame.minY + frame.minY - expandedDateFrame.minY))
                }
                place(strongSelf.viewsIconNode, besideDate(viewsIconFrame), shown: isExpanded)
                place(strongSelf.viewsNode, besideDate(viewsFrame), shown: isExpanded)
                // Expanded only: it fades where it is.
                place(strongSelf.chevronNode, chevronFrame, shown: isExpanded)
                place(strongSelf.showMoreNode, showMoreFrame, shown: isExpanded && showsShowMore)

                let hasLink: Bool
                if case .link = post.media {
                    hasLink = true
                } else {
                    hasLink = false
                }
                strongSelf.linkBarNode.frame = CGRect(x: 0.0, y: 0.0, width: E.linkBarWidth, height: linkBackgroundFrame.height)
                strongSelf.linkSiteNode.frame = linkSiteFrame
                strongSelf.linkTitleNode.frame = linkTitleFrame
                strongSelf.linkTextNode.frame = linkTextFrame
                place(strongSelf.linkBackgroundNode, linkBackgroundFrame, shown: isExpanded && hasLink)

                // The gallery: the thumbnail's square in compact, the album's strip (or the link image) expanded.
                let gallery = isExpanded ? galleryFrame : thumbnailFrame
                if let scrollView = strongSelf.galleryNode.view as? UIScrollView {
                    // Back to the first photo when the layout changes; an album scrolled sideways keeps its offset otherwise.
                    let origin = (!isExpanded || modeChanged) ? CGPoint() : scrollView.bounds.origin
                    let bounds = CGRect(origin: origin, size: gallery.size)
                    if scrollView.bounds != bounds {
                        transition.updateBounds(node: strongSelf.galleryNode, bounds: bounds)
                    }
                    let lastPhotoMaxX = (photoFrames.last?.maxX ?? 0.0) + E.rightInset
                    scrollView.contentSize = isExpanded ? CGSize(width: max(lastPhotoMaxX, gallery.width), height: gallery.height) : gallery.size
                    scrollView.isScrollEnabled = isExpanded && photoFrames.count > 1
                }
                transition.updatePosition(node: strongSelf.galleryNode, position: CGPoint(x: gallery.midX, y: gallery.midY))
                strongSelf.galleryNode.isHidden = photos.isEmpty
                for (index, photoNode) in strongSelf.photoNodes.enumerated() {
                    var frame: CGRect
                    if isExpanded, index < photoFrames.count {
                        frame = photoFrames[index]
                    } else if index == 0 {
                        frame = CGRect(origin: .zero, size: thumbnailFrame.size)
                    } else {
                        // Behind the thumbnail's right edge, clipped: expanding, the next photos slide in.
                        frame = CGRect(x: thumbnailFrame.width + C.spacing + CGFloat(index - 1) * (thumbnailFrame.width + C.spacing), y: 0.0, width: thumbnailFrame.width, height: thumbnailFrame.height)
                    }
                    transition.updateFrame(node: photoNode, frame: frame)
                    transition.updateCornerRadius(node: photoNode, cornerRadius: isExpanded ? E.mediaCornerRadius : C.thumbnailCornerRadius)
                }
            })
        }
    }

    /// As Telegram's chat photos (`TransformImageNode` + `chatMessagePhoto`): each photo is drawn off the main
    /// thread into a bitmap of the size it's shown at and handed to its layer ready, fading in. Set as
    /// `UIImage(named:)?.cgImage`, Core Animation decoded the 1200 × 900 progressive JPEGs in the commit that first
    /// showed them, on the main thread: a refresh bringing in new posts took ~80 ms of it, a hitch in the tuning
    /// panel's wave (measured on the simulator). Drawn to cover the photo's largest frame (the expanded album's),
    /// so the compact thumbnail and the morph between them only crop it (`scaleAspectFill`), as before.
    private func updatePhotos(_ names: [String], largestSizes: [CGSize]) {
        for node in self.photoNodes {
            node.removeFromSupernode()
        }
        self.photoNodes = zip(names, largestSizes).map { name, size in
            let node = TransformImageNode()
            node.isLayerBacked = true
            node.contentMode = .scaleAspectFill
            node.clipsToBounds = true
            node.backgroundColor = NewsFeedTheme.mediaPlaceholder
            node.contentAnimations = [.firstUpdate]
            node.setSignal(photoSignal(name: name))
            let apply = node.asyncLayout()(TransformImageArguments(corners: ImageCorners(), imageSize: size, boundingSize: size, intrinsicInsets: .zero))
            apply()
            self.galleryNode.addSubnode(node)
            return node
        }
    }
}

// MARK: - Text

/// The compact row's text: the title and the text run together on gray lines, two spaces apart.
private func compactText(_ post: NewsFeedPost) -> NSAttributedString {
    let body = plainText(post.text).replacingOccurrences(of: "\n", with: " ")
    let string = [post.title, body].compactMap { $0 }.joined(separator: "  ")
    // Plain gray, cashtags too: the compact row is a preview, tapped as a whole.
    return NSAttributedString(string: string, font: NewsFeedTheme.Compact.textFont, textColor: NewsFeedTheme.secondaryText)
}

/// The expanded post's text: the title in semibold, an empty line, the text with its bold spans and links.
private func expandedText(_ post: NewsFeedPost) -> NSAttributedString {
    typealias E = NewsFeedTheme.Expanded
    let result = NSMutableAttributedString()
    if let title = post.title {
        result.append(NSAttributedString(string: title + "\n\n", font: E.boldTextFont, textColor: NewsFeedTheme.primaryText))
    }
    // `**bold**` spans.
    let parts = post.text.components(separatedBy: "**")
    for (index, part) in parts.enumerated() {
        let font = index % 2 == 1 ? E.boldTextFont : E.textFont
        result.append(NSAttributedString(string: part, font: font, textColor: NewsFeedTheme.primaryText))
    }
    // Links and mentions.
    let string = result.string as NSString
    let pattern = try? NSRegularExpression(pattern: "(https?://\\S+|@\\w+)")
    pattern?.enumerateMatches(in: result.string, range: NSRange(location: 0, length: string.length)) { match, _, _ in
        if let range = match?.range {
            result.addAttribute(.foregroundColor, value: NewsFeedTheme.link, range: range)
        }
    }
    addCashtags(to: result)
    return result
}

// MARK: - Cashtags

/// Marks a cashtag's characters (its value is the cashtag, "$GRAM").
let newsFeedCashtagAttribute = NSAttributedString.Key("NewsFeedCashtag")

/// "$GRAM": a "$" and 2–10 Latin letters, not inside a word or an amount ("$5" isn't one).
private let cashtagPattern = try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}$])\\$[A-Za-z]{2,10}(?![\\p{L}\\p{N}])")

/// The post's cashtags in the link color, tappable.
private func addCashtags(to string: NSMutableAttributedString) {
    let text = string.string as NSString
    cashtagPattern?.enumerateMatches(in: string.string, range: NSRange(location: 0, length: text.length)) { match, _, _ in
        guard let range = match?.range else {
            return
        }
        string.addAttribute(.foregroundColor, value: NewsFeedTheme.link, range: range)
        string.addAttribute(newsFeedCashtagAttribute, value: text.substring(with: range).uppercased(), range: range)
    }
}

/// The cashtag under `location` (in the row's coordinates) in `textNode`, with its range.
private func cashtagAt(_ location: CGPoint, in textNode: TextNode) -> (String, NSRange)? {
    guard textNode.alpha > 0.0, let layout = textNode.cachedLayout, textNode.frame.insetBy(dx: -4.0, dy: -4.0).contains(location) else {
        return nil
    }
    let point = CGPoint(x: location.x - textNode.frame.minX, y: location.y - textNode.frame.minY)
    guard let (index, attributes) = layout.attributesAtPoint(point, orNearest: false), let cashtag = attributes[newsFeedCashtagAttribute] as? String,
          let string = layout.attributedString else {
        return nil
    }
    var range = NSRange()
    _ = string.attribute(newsFeedCashtagAttribute, at: index, longestEffectiveRange: &range, in: NSRange(location: 0, length: string.length))
    return (cashtag, range)
}

private func plainText(_ text: String) -> String {
    return text.replacingOccurrences(of: "**", with: "")
}

// MARK: - Images

enum NewsFeedImages {
    /// Telegram's verified check: a blue rosette with a white tick (SF Symbols' is the same shape).
    static func verified(size: CGFloat) -> UIImage? {
        let configuration = UIImage.SymbolConfiguration(pointSize: size * 0.82, weight: .semibold)
        guard let symbol = UIImage(systemName: "checkmark.seal.fill", withConfiguration: configuration) else {
            return nil
        }
        return generateImage(CGSize(width: size, height: size), rotatedContext: { canvasSize, context in
            context.clear(CGRect(origin: .zero, size: canvasSize))
            UIGraphicsPushContext(context)
            // The tick in white under the rosette's cut-out.
            context.setFillColor(UIColor.white.cgColor)
            context.fillEllipse(in: CGRect(origin: .zero, size: canvasSize).insetBy(dx: canvasSize.width * 0.22, dy: canvasSize.height * 0.22))
            let tinted = symbol.withTintColor(NewsFeedTheme.verified, renderingMode: .alwaysOriginal)
            let symbolSize = tinted.size
            tinted.draw(in: CGRect(x: (canvasSize.width - symbolSize.width) / 2.0, y: (canvasSize.height - symbolSize.height) / 2.0, width: symbolSize.width, height: symbolSize.height))
            UIGraphicsPopContext()
        })
    }

    /// Gray like the numbers. Drawn into a bitmap: `ASImageNode` draws a symbol image's template, so a
    /// `withTintColor` symbol came out black.
    static let views: UIImage? = {
        let configuration = UIImage.SymbolConfiguration(pointSize: 9.0, weight: .regular)
        guard let symbol = UIImage(systemName: "eye", withConfiguration: configuration)?.withTintColor(NewsFeedTheme.secondaryText, renderingMode: .alwaysOriginal) else {
            return nil
        }
        return UIGraphicsImageRenderer(size: symbol.size).image { _ in
            symbol.draw(at: .zero)
        }
    }()

    /// The disclosure chevron after the date: 5×9pt, 1.33pt stroke.
    static let chevron: UIImage? = generateImage(CGSize(width: 6.0, height: 10.0), rotatedContext: { size, context in
        context.clear(CGRect(origin: .zero, size: size))
        context.setStrokeColor(UIColor(rgb: 0xBAB9BD).cgColor)
        context.setLineWidth(1.33)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.move(to: CGPoint(x: 1.0, y: 1.0))
        context.addLine(to: CGPoint(x: 5.0, y: 5.0))
        context.addLine(to: CGPoint(x: 1.0, y: 9.0))
        context.strokePath()
    })

    private static var avatarCache: [String: UIImage] = [:]

    /// A 36pt circle (the expanded size; the compact 16pt one is the same image scaled down).
    static func avatar(_ channel: NewsFeedChannel) -> UIImage? {
        if let image = avatarCache[channel.id] {
            return image
        }
        let size = CGSize(width: NewsFeedTheme.Expanded.avatarSize, height: NewsFeedTheme.Expanded.avatarSize)
        let image = generateImage(size, rotatedContext: { size, context in
            let bounds = CGRect(origin: .zero, size: size)
            context.clear(bounds)
            context.addEllipse(in: bounds)
            context.clip()
            switch channel.avatar {
            case let .image(name):
                if let image = UIImage(named: name) {
                    UIGraphicsPushContext(context)
                    let scale = max(size.width / image.size.width, size.height / image.size.height)
                    let drawSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                    image.draw(in: CGRect(x: (size.width - drawSize.width) / 2.0, y: (size.height - drawSize.height) / 2.0, width: drawSize.width, height: drawSize.height))
                    UIGraphicsPopContext()
                }
            case let .letters(letters, top, bottom):
                let colors = [UIColor(rgb: top).cgColor, UIColor(rgb: bottom).cgColor] as CFArray
                if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 1.0]) {
                    context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0.0, y: size.height), options: [])
                }
                UIGraphicsPushContext(context)
                let font = UIFont.systemFont(ofSize: 15.0, weight: .semibold)
                let string = NSAttributedString(string: letters, attributes: [.font: font, .foregroundColor: UIColor.white])
                let textSize = string.size()
                string.draw(at: CGPoint(x: (size.width - textSize.width) / 2.0, y: (size.height - textSize.height) / 2.0))
                UIGraphicsPopContext()
            }
        })
        avatarCache[channel.id] = image
        return image
    }
}
