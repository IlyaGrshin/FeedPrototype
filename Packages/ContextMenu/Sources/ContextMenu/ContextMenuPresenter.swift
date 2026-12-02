// App-facing entry point (not in Telegram): a reference source for any UIView and a one-call presenter, the way
// Telegram's bar buttons do it (`ContextReferenceButtonComponent` → `ContextController(source: .reference(…))`).
import Foundation
import UIKit
import Display
import SwiftSignalKit
import LensTransition
import ComponentFlow
import GlassBackgroundComponent

/// The view a menu grows out of and folds back into. With `morphs` (the default), the view opts in to UIKit's
/// liquid morph (`morphsIntoContextMenu`): the menu takes the source's place and morphs out of it, as the system
/// `UIMenu` does out of a glass bar button; without it, the menu springs out below the view (Telegram's scale-in).
public final class ContextMenuReferenceSource: ContextReferenceContentSource {
    private weak var view: UIView?
    private let sourcePath: UIBezierPath?
    private let insets: UIEdgeInsets
    private let actionsPosition: ContextControllerReferenceViewInfo.ActionsPosition

    public init(view: UIView, sourcePath: UIBezierPath? = nil, insets: UIEdgeInsets = .zero, actionsPosition: ContextControllerReferenceViewInfo.ActionsPosition = .bottom, morphs: Bool = true) {
        self.view = view
        self.sourcePath = sourcePath
        self.insets = insets
        self.actionsPosition = actionsPosition
        view.morphsIntoContextMenu = morphs
    }

    public func transitionInfo() -> ContextControllerReferenceViewInfo? {
        guard let view = self.view else {
            return nil
        }
        let screenBounds = view.window?.bounds ?? view.bounds
        return ContextControllerReferenceViewInfo(
            referenceView: view,
            contentAreaInScreenSpace: screenBounds,
            insets: self.insets,
            actionsPosition: self.actionsPosition,
            sourcePath: self.sourcePath
        )
    }
}

public enum ContextMenuPresenter {
    /// How long after a close starts the closing drop has settled into the stand-in, as it looks (recorded at 60 fps
    /// on the simulator: 0.5 s in it still differed from rest by 1.6/255 on average, 0.67 s in by 0.6). The stand-in
    /// is swapped for the source then at the latest: UIKit reports the morph complete only once every spring has
    /// settled, about a second after a close, and sometimes never, which left the stand-in on the bar for good,
    /// caught in a mid-morph shape.
    public static let standInSettleDuration: Double = 0.7

    /// Opens a menu of `items` out of `sourceView` in its window. `sourcePath` is the source's visible shape in its
    /// bounds (a glass capsule: `UIBezierPath(roundedRect: bounds, cornerRadius: bounds.height / 2)`); without one,
    /// UIKit infers it. Returns the controller (for `dismiss`, `pushItems`, `setItems`), or nil without a window.
    ///
    /// `usesStandIn` is for a source that doesn't draw all of its own look, like the capsule SwiftUI's bar hosts each
    /// item in (`UIPlatformGlassInteractionView`), whose glass SwiftUI renders elsewhere, in one shared layer for the
    /// whole bar. Morphing out of that view itself, UIKit hid it until it reported the closing morph complete, and
    /// SwiftUI took the button's glass out of the bar meanwhile: the menu folded back into bare dots, and the glass
    /// came back a second later (or not at all if UIKit never reported it). With a stand-in, the menu morphs out of
    /// and into a glass capsule of its own in the source's place, with the source's glyph, which UIKit may hide as long
    /// as it likes, and the source is hidden by the presenter from the opening until UIKit reports the close complete
    /// (or `standInSettleDuration` into the close, whichever comes first); the stand-in goes in the same frame (the two look the same at rest and the swap shows no change; kept 0.15 s
    /// longer, their rims doubled). It has to be glass: the closing drop merges into the destination's glass, and into
    /// a stand-in without any (a bitmap of the capsule, whose backdrop `render(in:)` can't draw) it dissolved into
    /// nothing, and the button popped back in after it. The glyph is the source's layer tree drawn with
    /// `render(in:)`, which skips filters: SwiftUI's bar glyphs are white templates colored by a vibrancy filter, so
    /// `standInTint` colors its shape (nil keeps its colors).
    @discardableResult
    public static func present(
        items: ContextController.Items,
        sourceView: UIView,
        sourcePath: UIBezierPath? = nil,
        theme: ContextMenuTheme = .day,
        morphs: Bool = true,
        usesStandIn: Bool = false,
        standInTint: UIColor? = nil,
        dismissed: (() -> Void)? = nil
    ) -> ContextControllerImpl? {
        guard let window = sourceView.window else {
            return nil
        }
        var referenceView = sourceView
        var standIn: StandInHostView?
        var sourceHiding: AnyObject?
        if usesStandIn, morphs, LensTransitionContainer.isMorphSupported, !sourceView.bounds.isEmpty {
            // A bitmap of the glyph in a glass effect view under a full-screen host: UIKit's morph turned down a
            // `snapshotView` (the menu faded in instead), and a view straight in the window too; a snapshot view
            // inside a plain one morphed but without its glyph (a portal of a replicant draws nothing), and
            // `drawHierarchy` drew nothing of SwiftUI's glyph. The morph targets the effect view itself, so its
            // backdrop takes part in the shape transition (as `GlassBackgroundView.transitionView`).
            // Without the press glow SwiftUI's glass adds while pressed (a faint halo the alpha stretch below would
            // bring out).
            let glows = Self.subviews(of: sourceView).filter { !$0.isHidden && String(describing: type(of: $0)).contains("Glow") }
            glows.forEach { $0.isHidden = true }
            var image = UIGraphicsImageRenderer(bounds: sourceView.bounds).image { context in
                sourceView.layer.render(in: context.cgContext)
            }
            glows.forEach { $0.isHidden = false }
            if let standInTint {
                // The menu opens as the finger lifts, while the bar still draws the button pressed: its glyph dimmed
                // (to ~35% on the iPhone, held so through the whole fold back) and its capsule scaled up. The glyph
                // is a single-color shape, so its coverage is stretched back to full, then colored into the bitmap
                // (not by the image view's tint: glass content re-tints template images).
                let color = standInTint.resolvedColor(with: sourceView.traitCollection)
                image = Self.opaqueGlyph(image, color: color) ?? image
            }
            // The source's resting frame, without the pressed capsule's scale-up (the stand-in landed a few points
            // off and jumped into place at the swap): its size, around its center, which the press scales about.
            let center = sourceView.convert(CGPoint(x: sourceView.bounds.midX, y: sourceView.bounds.midY), to: window)
            let frame = CGRect(x: center.x - sourceView.bounds.width * 0.5, y: center.y - sourceView.bounds.height * 0.5, width: sourceView.bounds.width, height: sourceView.bounds.height)
            let host = StandInHostView(frame: window.bounds)
            host.sourceRect = frame
            // Telegram's own glass button container, which the morph knows (`LensTransitionContainer` morphs its
            // native effect view and keys the morph by the container): a bare `UIVisualEffectView` with a glass
            // effect drew pale on the iPhone, glyph included: the container's `EffectSettingsContainerView` pins the
            // glass's backdrop luma (Display's swizzle of `backdropLayer:didChangeLuma:`), which glass otherwise
            // adapts to. Untinted, as the bar's own glass (the panel tint showed at the swap).
            let container = GlassContextExtractableContainer(frame: frame)
            container.update(size: frame.size, cornerRadius: min(frame.width, frame.height) * 0.5, isDark: sourceView.traitCollection.userInterfaceStyle == .dark, tintColor: .init(kind: .custom(style: .default, color: UIColor(white: 1.0, alpha: 0.0))), transition: .immediate)
            let imageView = UIImageView(image: image)
            imageView.frame = container.contentView.bounds.isEmpty ? CGRect(origin: .zero, size: frame.size) : container.contentView.bounds
            container.contentView.addSubview(imageView)
            host.addSubview(container)
            window.addSubview(host)
            standIn = host
            referenceView = container
            sourceHiding = LiquidMorphTransition.sourceVisibilityAssertion(for: sourceView)
        }
        let source = ContextMenuReferenceSource(view: referenceView, sourcePath: sourcePath, morphs: morphs)
        let controller = makeContextController(theme: theme, source: .reference(source), items: .single(items))
        var swapped = false
        let swap = {
            guard !swapped else { return }
            swapped = true
            sourceHiding = nil
            standIn?.removeFromSuperview()
        }
        standIn?.touchedWhileClosing = swap
        controller.dismissed = {
            standIn?.isClosing = true
            if standIn != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + standInSettleDuration, execute: swap)
            }
            dismissed?()
        }
        controller.animatedOut = swap
        controller.present(in: window)
        return controller
    }

    private static func subviews(of view: UIView) -> [UIView] {
        return view.subviews + view.subviews.flatMap { subviews(of: $0) }
    }

    /// `image`'s alpha stretched so its most covered pixel is opaque, filled with `color`.
    private static func opaqueGlyph(_ image: UIImage, color: UIColor) -> UIImage? {
        guard let cgImage = image.cgImage else { return nil }
        let width = cgImage.width, height = cgImage.height
        var alpha = [UInt8](repeating: 0, count: width * height)
        guard let context = CGContext(data: &alpha, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return nil }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let peak = alpha.max(), peak > 0 else { return nil }
        let gain = 255.0 / Double(peak)
        for index in alpha.indices {
            alpha[index] = UInt8(min(255.0, (Double(alpha[index]) * gain).rounded()))
        }
        guard let mask = context.makeImage() else { return nil }
        let size = image.size
        return UIGraphicsImageRenderer(size: size, format: image.imageRendererFormat).image { renderer in
            let cg = renderer.cgContext
            cg.translateBy(x: 0, y: size.height)
            cg.scaleBy(x: 1, y: -1)
            cg.clip(to: CGRect(origin: .zero, size: size), mask: mask)
            color.setFill()
            cg.fill(CGRect(origin: .zero, size: size))
        }.withRenderingMode(.alwaysOriginal)
    }
}

/// Holds the stand-in above the app's content. A closing menu lets touches through (`ContextControllerNode.animateOut`
/// turns its interaction off) while the source is still hidden, so a tap on the source then — to open the menu again —
/// pressed its glass while it was invisible: SwiftUI's glass interaction never played the release, and the capsule
/// came back stuck in its pressed shape, enlarged and stretched (logged on the iPhone: 50pt instead of 44, its press
/// glow still in). A touch near the source while the menu closes swaps the source back first, in the hit test,
/// before the touch reaches it, so its glass is pressed visible and the tap opens the menu again.
final class StandInHostView: UIView {
    var sourceRect: CGRect = .zero
    var isClosing = false
    var touchedWhileClosing: (() -> Void)?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if isClosing, sourceRect.insetBy(dx: -16, dy: -16).contains(point) {
            let touched = touchedWhileClosing
            touchedWhileClosing = nil
            touched?()
        }
        return nil
    }
}
