import Foundation
import UIKit
import Display
import ComponentFlow
import GlassBackgroundComponent

/// Hosts custom menu content and morphs it using UIKit's lower-level liquid renderer.
/// The parent owns this view's frame; previews handle conversion between source windows.
public final class LensTransitionContainer: UIView {
    private let backgroundView = GlassBackgroundView()
    private var morph: AnyObject?
    private var sourcePreview: UITargetedPreview?
    private var sourceSizeAtOpen: CGSize?
    private var sourceVisibilityAssertion: AnyObject?
    private var menuVisibilityAssertion: AnyObject?
    private weak var originalSourceView: UIView?
    private var isPresenting = false
    private var pendingLayout: (CGSize, CGFloat, Bool, GlassBackgroundView.TintColor)?

    public var nativeBlurRadius: CGFloat? {
        get {
            return self.backgroundView.nativeBlurRadius
        }
        set {
            self.backgroundView.nativeBlurRadius = newValue
        }
    }
    private var cornerRadius: CGFloat = 30.0
    /// Not in Telegram: the top corners' radius when it differs from the bottom ones' (`cornerRadius`). UIKit's morph
    /// takes one radius from its previews (given a per-corner `visiblePath` it drew the menu nearly square until it
    /// handed the view back), so it is given the top one and `MorphCornerDriver` puts the per-corner radii on the
    /// shape it draws while it runs. Should that find nothing, the glass holds the top radius all round, as the morph
    /// draws it, and the bottom corners open out to theirs once the opening morph has handed the view back.
    public var topCornerRadius: CGFloat?
    private var holdsUniformShape = false
    private var cornerDriver: MorphCornerDriver?
    private var shapeLayout: (size: CGSize, isDark: Bool, tintColor: GlassBackgroundView.TintColor)?
    private var sourceLease: ContextMenuSourceLease?
    private var replacementVisibilityAssertion: AnyObject?
    /// Not in Telegram: the menu closes by folding its own glass into the source's (`fold(into:)`), not through UIKit's
    /// morph, for a source that is a `GlassContextExtractableContainer`. UIKit's morph draws the closing menu with
    /// glass of its own, clearer than a frosted menu's at rest and without its vibrant labels, and swaps it in on the
    /// host's clock, so a slowed recording showed the menu's material jump before the fold moved.
    public var foldsIntoSource = false
    private var isFolding = false
    private var foldDriver: FoldDriver?

    public static var isMorphSupported: Bool {
        if #available(iOS 26.0, *) {
            return LiquidMorphTransition.isSupported
        }
        return false
    }

    public var contentsView: UIView {
        return self.backgroundView.contentView
    }

    public override init(frame: CGRect) {
        super.init(frame: frame)
        self.addSubview(self.backgroundView)
        self.backgroundView.contentView.clipsToBounds = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.restoreSourceViews()
    }

    private func restoreSourceViews() {
        self.sourceLease = nil
    }

    public func update(size: CGSize, cornerRadius: CGFloat, isDark: Bool, tintColor: GlassBackgroundView.TintColor = .init(kind: .panel), transition: ComponentTransition) {
        // The fold owns the glass's geometry until the menu is gone.
        if self.isFolding {
            return
        }
        self.cornerRadius = cornerRadius
        // UIKit temporarily owns the presentation geometry during a morph. Keep the
        // destination model geometry stable until it has returned the view to us.
        if #available(iOS 26.0, *), let morph = self.morph as? LiquidMorphTransition, morph.isAnimating {
            self.pendingLayout = (size, cornerRadius, isDark, tintColor)
            return
        }
        transition.setBounds(view: self.backgroundView, bounds: CGRect(origin: .zero, size: size))
        transition.setPosition(view: self.backgroundView, position: CGPoint(x: size.width * 0.5, y: size.height * 0.5))
        self.shapeLayout = (size, isDark, tintColor)
        self.applyShape(transition: transition)
    }

    /// The radius the morph is given and the glass holds while one runs.
    private var morphCornerRadius: CGFloat {
        return self.topCornerRadius ?? self.cornerRadius
    }

    private func applyShape(transition: ComponentTransition) {
        guard let (size, isDark, tintColor) = self.shapeLayout else { return }
        guard let topCornerRadius = self.topCornerRadius else {
            self.backgroundView.update(size: size, cornerRadius: self.cornerRadius, isDark: isDark, tintColor: tintColor, transition: transition)
            transition.setCornerRadius(layer: self.contentsView.layer, cornerRadius: self.cornerRadius)
            return
        }
        // Per-corner radii throughout, all four the top one while held: the glass animates between corner
        // configurations, not from a layer corner radius to one (that jumped in a frame).
        let top = min(topCornerRadius, size.height * 0.5)
        let bottom = self.holdsUniformShape ? top : min(self.cornerRadius, size.height * 0.5)
        self.backgroundView.update(size: size, cornerRadii: GlassBackgroundView.CornerRadii(topLeft: top, topRight: top, bottomLeft: bottom, bottomRight: bottom), isDark: isDark, tintColor: tintColor, transition: transition)
        let corners = UICornerConfiguration.corners(topLeftRadius: .fixed(top), topRightRadius: .fixed(top), bottomLeftRadius: .fixed(bottom), bottomRightRadius: .fixed(bottom))
        if transition.animation.isImmediate {
            self.contentsView.cornerConfiguration = corners
        } else {
            UIView.animate(withDuration: 0.3, delay: 0.0, usingSpringWithDamping: 1.0, initialSpringVelocity: 0.0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.contentsView.cornerConfiguration = corners
            }
        }
    }

    /// Before a morph: the glass takes the one radius the morph draws.
    private func holdUniformShape() {
        guard self.topCornerRadius != nil, !self.holdsUniformShape else { return }
        self.holdsUniformShape = true
        self.applyShape(transition: .immediate)
    }

    /// After a morph has started: its shape gets the per-corner radii, and once that has worked the glass (hidden by
    /// the morph meanwhile) takes them too, so it's in that shape when UIKit hands it back.
    private func driveMorphCorners() {
        self.cornerDriver?.stop()
        self.cornerDriver = nil
        guard let topCornerRadius = self.topCornerRadius, let window = self.window else { return }
        let bottomCornerRadius = self.cornerRadius
        self.cornerDriver = MorphCornerDriver(window: window, top: topCornerRadius, bottom: bottomCornerRadius, applied: { [weak self] in
            guard let self, self.holdsUniformShape else { return }
            self.holdsUniformShape = false
            self.applyShape(transition: .immediate)
        })
    }

    private func stopDrivingMorphCorners() {
        self.cornerDriver?.stop()
        self.cornerDriver = nil
    }

    public func animateIn(from sourceView: UIView, sourceRect: CGRect, sourcePath: UIBezierPath?, alongsideAnimations: @escaping () -> Void = {}) {
        self.backgroundView.alpha = 1.0
        guard #available(iOS 26.0, *), Self.isMorphSupported, sourceView.superview != nil,
              sourceView.window != nil, self.window != nil, !sourceRect.isEmpty else {
            self.fadeIn(alongsideAnimations: alongsideAnimations)
            return
        }
        let parameters = Self.previewParameters(sourceView: sourceView, sourceRect: sourceRect, sourcePath: sourcePath)
        self.originalSourceView = sourceView
        self.sourceSizeAtOpen = (sourceView as? ContextExtractableContainer)?.normalState.size
        self.sourceLease = ContextMenuSourceLease(source: sourceView, decorations: ContextReferenceContentNode.additionalSourceViews(for: sourceView), makeContent: ContextReferenceContentNode.makeSourceContent(for: sourceView))
        let previewView = self.sourceLease?.content?.view ?? (sourceView as? GlassContextExtractableContainer)?.transitionView ?? sourceView
        guard let source = LiquidMorphTransition.sourcePreview(for: previewView, parameters: parameters) else {
            self.restoreSourceViews()
            self.fadeIn(alongsideAnimations: alongsideAnimations)
            return
        }
        self.holdUniformShape()
        let menu = self.makeMenuPreview()
        self.sourcePreview = source
        let sourceAttachment = source.target.container.convert(source.target.center, to: self)
        let morph = LiquidMorphTransition()
        self.morph = morph
        self.isPresenting = true
        GlassBackgroundView.morphBlurRadius = self.nativeBlurRadius
        if !morph.animate(from: source, to: menu, attachment: sourceAttachment, in: self, sourceIdentity: sourceView, alongsideAnimations: { [weak self] in
            if let self {
                self.sourceVisibilityAssertion = LiquidMorphTransition.sourceVisibilityAssertion(for: source.view)
            }
            alongsideAnimations()
        }, completion: { [weak self] in
            if self?.nativeBlurRadius != nil {
                GlassBackgroundView.morphBlurRadius = nil
            }
            // A close that took over this opening owns the menu from then on.
            guard let self, self.isPresenting else { return }
            self.isPresenting = false
            if let (size, radius, dark, tint) = self.pendingLayout {
                self.pendingLayout = nil
                self.update(size: size, cornerRadius: radius, isDark: dark, tintColor: tint, transition: .immediate)
            }
            self.stopDrivingMorphCorners()
            if self.holdsUniformShape {
                self.holdsUniformShape = false
                self.applyShape(transition: .spring(duration: 0.3))
            }
        }) {
            GlassBackgroundView.morphBlurRadius = nil
            self.isPresenting = false
            self.morph = nil
            self.sourceVisibilityAssertion = nil
            self.restoreSourceViews()
            self.fadeIn(alongsideAnimations: alongsideAnimations)
            return
        }
        self.driveMorphCorners()
    }

    /// `currentSource` is the source resolved now, as `animateIn` was given it at opening. The menu closes into it, so a
    /// source whose size changed while the menu was open (an action applied before its menu closes) takes the menu back
    /// at its new size, not the one it opened from. It can also be a different view: a source may hand its contents to
    /// a new view while the menu is open, and the menu then closes into that view.
    public func animateOut(currentSource: (view: UIView, sourceRect: CGRect, sourcePath: UIBezierPath?)? = nil, alongsideAnimations: @escaping () -> Void = {}, completion: @escaping () -> Void) {
        // A close requested while the menu is still opening starts now and takes over the
        // running morph. UIKit reports an opening complete about a second after the menu
        // looks open, so waiting for it left an open menu that ignored taps until then.
        let interruptsPresentation = self.isPresenting
        if self.foldsIntoSource, !interruptsPresentation, let source = (currentSource?.view ?? self.originalSourceView) as? GlassContextExtractableContainer, self.fold(into: source, alongsideAnimations: alongsideAnimations, completion: completion) {
            return
        }
        self.isPresenting = false
        self.sourceLease?.content?.updateGeometry()
        // A close that takes over a running opening keeps the morph item UIKit holds for the
        // opening's source: keyed by that view's identity, it lands where the opening recorded
        // the view, and UIKit keeps the view hidden until the morph ends. A replacement view is a
        // destination the morph has not seen, so the close lands on it as it is now.
        let replacement = currentSource.flatMap { $0.view !== self.originalSourceView && $0.view.window != nil ? $0.view : nil }
        if #available(iOS 26.0, *), let morph = self.morph as? LiquidMorphTransition,
           let originalSourceView = self.originalSourceView, (replacement ?? originalSourceView).window != nil,
           let source = self.sourcePreview, self.backgroundView.window != nil,
           let destination = LiquidMorphTransition.sourcePreview(for: replacement ?? source.view, parameters: self.closingParameters(source.parameters, sourceView: replacement ?? originalSourceView, currentSource: currentSource), usePresentationTransform: true) {
            // Resolve the visible shape in its current parent, including any live
            // source transform, as UIKit does for its dismissal preview.
            let attachment = destination.target.container.convert(destination.target.center, to: self)
            self.holdUniformShape()
            let menu = self.makeMenuPreview()
            let blurRadius = self.nativeBlurRadius
            GlassBackgroundView.morphBlurRadius = blurRadius
            if morph.animate(from: menu, to: destination, attachment: attachment, in: self, sourceIdentity: originalSourceView, interruptingCurrent: interruptsPresentation, alongsideAnimations: { [weak self] in
                // The menu is this morph's source. UIKit puts it back on screen, fully open,
                // when it tears the morph down, and our completion (which hides it) only runs
                // a main-queue turn later; a frame in between showed the open menu once. Hold
                // it hidden until then, as opening holds the button for the menu's lifetime.
                self?.menuVisibilityAssertion = LiquidMorphTransition.sourceVisibilityAssertion(for: menu.view)
                if let replacement {
                    // As the opening holds its source hidden, until the menu has closed into it.
                    self?.replacementVisibilityAssertion = LiquidMorphTransition.sourceVisibilityAssertion(for: replacement)
                }
                alongsideAnimations()
            }, completion: { [weak self] in
                if blurRadius != nil {
                    GlassBackgroundView.morphBlurRadius = nil
                }
                self?.finishDismissal()
                completion()
            }) {
                self.driveMorphCorners()
                return
            }
            GlassBackgroundView.morphBlurRadius = nil
        }
        // A source can disappear because the action removed it or navigation
        // changed. In that case finish normally without constructing an invalid preview.
        UIView.animate(withDuration: 0.15, animations: {
            self.backgroundView.alpha = 0.0
            alongsideAnimations()
        }, completion: { [weak self] _ in
            self?.finishDismissal()
            completion()
        })
    }

    /// When the fold hands the glass back: its springs have settled by then (to well under a point). Before the
    /// presenter's own deadline for a stand-in (`ContextMenuPresenter.standInSettleDuration`, 0.7 s).
    private static let foldHandover: Double = 0.6

    /// UIKit's closing morph, measured: the presentation frames of its two `LensingSDFLayer` elements logged every
    /// frame on the iOS 27.1 simulator (the tuning panel, 390×504pt, closing into a 44pt bar capsule), each channel
    /// fitted with a spring from rest (`FoldSpring`: response, damping, initial velocity in fractions of the way per
    /// second, positive away from the target), all within 1% of the way. The menu shrinks about the source's center,
    /// keeping roughly its proportions, down to a dot of 9% of the source's size, which its glass merges into; its
    /// center falls behind its size vertically, so its top edge first comes down. The source grows out of an 11pt drop
    /// inside the menu (0.93 and 1.3 source sizes right of and below its center), on its way to its place.
    private enum Fold {
        static let menuWidth = FoldSpring(response: 0.478, damping: 0.815, velocity: 0.1)
        static let menuHeight = FoldSpring(response: 0.436, damping: 0.845, velocity: -0.2)
        static let menuX = FoldSpring(response: 0.488, damping: 0.8, velocity: -0.1)
        static let menuY = FoldSpring(response: 0.45, damping: 0.79, velocity: 7.0)
        static let sourceSize = FoldSpring(response: 0.492, damping: 0.8, velocity: -0.2)
        static let sourceX = FoldSpring(response: 0.488, damping: 0.8, velocity: -0.1)
        static let sourceY = FoldSpring(response: 0.414, damping: 0.58, velocity: 0.6)
        static let menuEndScale: CGFloat = 3.9 / 44.0
        static let sourceStartScale: CGFloat = 11.0 / 44.0
        static let sourceStartOffset = CGPoint(x: 41.0 / 44.0, y: 57.0 / 44.0)
        static let contentFadeDuration: Double = 0.1
        /// When the source's glyph fades in: as its drop comes out of the shrinking menu, about halfway to its place.
        static let glyphFadeIn: ClosedRange<Double> = 0.12...0.24
    }

    /// The source's glass is lent into this container's glass container (the menu's glass sits in a
    /// `GlassBackgroundContainerView`), so both are shapes of one `UIGlassContainerEffect`, and the menu's own glass,
    /// frosted as it was at rest, folds into it on UIKit's paths and springs (`Fold`): the content fades in the first
    /// frames, as UIKit's portal of it does, the source's glyph comes in scaled with its drop, and the two drops merge
    /// as they meet.
    /// False if the source can't lend its glass now.
    private func fold(into source: GlassContextExtractableContainer, alongsideAnimations: @escaping () -> Void, completion: @escaping () -> Void) -> Bool {
        guard source.window != nil, self.window != nil, self.backgroundView.window != nil, !source.isGlassLent,
              let (_, isDark, tintColor) = self.shapeLayout, let sourceTint = source.glassTintColor else {
            return false
        }
        guard let glass = source.lendGlass() as? GlassBackgroundView else {
            source.reclaimGlass()
            return false
        }
        let target = glass.convert(glass.bounds, to: self)
        guard !target.isEmpty else {
            source.reclaimGlass()
            return false
        }
        self.isPresenting = false
        self.isFolding = true
        self.stopDrivingMorphCorners()
        self.morph = nil
        self.sourcePreview = nil
        // The opening morph held the source hidden while the menu was open.
        self.sourceVisibilityAssertion = nil

        let start = self.backgroundView.frame
        let center = CGPoint(x: target.midX, y: target.midY)
        let sourceSize = target.width
        let endSize = sourceSize * Fold.menuEndScale
        let topRadius = min(self.topCornerRadius ?? self.cornerRadius, start.height * 0.5)
        let bottomRadius = min(self.cornerRadius, start.height * 0.5)
        let dropStart = CGPoint(x: center.x + sourceSize * Fold.sourceStartOffset.x, y: center.y + sourceSize * Fold.sourceStartOffset.y)
        let dropStartSize = sourceSize * Fold.sourceStartScale

        self.insertSubview(glass, belowSubview: self.backgroundView)
        // The source's glyph scales with its drop, as UIKit's portal of it does: the views in the glass's content
        // view, centered in the drop. Not the content view itself: the effect view lays that out (to its bounds),
        // so the glyph sat in the drop's top left corner and jumped into place as the source came back.
        let glyphs = glass.contentView.subviews.map { (view: $0, center: $0.center, transform: $0.transform) }
        let content = self.contentsView.subviews
        // Glass in the content leaves as glass does, by its effect: hidden or faded through its ancestors, its shape
        // stayed drawn in the menu's glass container (a pale ghost of a glass drop in the panel, until the handover).
        let contentGlass = content.flatMap { Self.glassViews(in: $0) }
        UIView.animate(withDuration: Fold.contentFadeDuration) {
            for view in contentGlass {
                view.effect = nil
            }
        }
        UIView.animate(withDuration: 0.15) {
            alongsideAnimations()
        }

        func lerp(_ a: CGFloat, _ b: CGFloat, _ remaining: CGFloat) -> CGFloat {
            return b + (a - b) * remaining
        }
        let apply: (Double) -> Void = { [self] t in
            let width = max(1.0, lerp(start.width, endSize, Fold.menuWidth.value(at: t)))
            let height = max(1.0, lerp(start.height, endSize, Fold.menuHeight.value(at: t)))
            let x = lerp(start.midX, center.x, Fold.menuX.value(at: t))
            let y = lerp(start.midY, center.y, Fold.menuY.value(at: t))
            let frame = CGRect(x: x - width * 0.5, y: y - height * 0.5, width: width, height: height)
            // The corners round toward the drop's circle as the menu shrinks.
            let shrink = 1.0 - min(1.0, max(0.0, (width - endSize) / (start.width - endSize)))
            let circle = min(width, height) * 0.5
            let top = min(lerp(topRadius, circle, 1.0 - shrink), circle)
            let bottom = min(lerp(bottomRadius, circle, 1.0 - shrink), circle)
            self.backgroundView.frame = frame
            self.backgroundView.update(size: frame.size, cornerRadii: GlassBackgroundView.CornerRadii(topLeft: top, topRight: top, bottomLeft: bottom, bottomRight: bottom), isDark: isDark, tintColor: tintColor, transition: .immediate)
            self.contentsView.cornerConfiguration = .corners(topLeftRadius: .fixed(top), topRightRadius: .fixed(top), bottomLeftRadius: .fixed(bottom), bottomRightRadius: .fixed(bottom))
            // The content stays centered in the shrinking glass (the panel's checkmark in the middle of the drop),
            // clipped by it: in the glass's content view it hung from the glass's top left corner, and held in place
            // on screen it was left beside the glass as the glass went off toward the source.
            self.contentsView.bounds.origin = CGPoint(x: (start.width - width) * 0.5, y: (start.height - height) * 0.5)
            // The content is gone in the first frames, as UIKit's portal of it is (compared side by side at 60 fps:
            // two frames in it was barely there), and not scaled: scaled with
            // the glass, the glass in it (the sliders' thumbs) stayed behind in the menu's glass container as a
            // frosted blob beside the source until the handover. Hidden once faded, so none of it draws.
            let fade = min(1.0, t / Fold.contentFadeDuration)
            let alpha = CGFloat(1.0 - fade * fade * (3.0 - 2.0 * fade))
            for view in content {
                view.alpha = alpha
                view.isHidden = alpha == 0.0
            }

            let dropSize = max(1.0, lerp(dropStartSize, sourceSize, Fold.sourceSize.value(at: t)))
            glass.bounds = CGRect(origin: .zero, size: CGSize(width: dropSize, height: dropSize))
            glass.center = CGPoint(x: lerp(dropStart.x, center.x, Fold.sourceX.value(at: t)), y: lerp(dropStart.y, center.y, Fold.sourceY.value(at: t)))
            glass.update(size: CGSize(width: dropSize, height: dropSize), cornerRadius: dropSize * 0.5, isDark: isDark, tintColor: sourceTint, transition: .immediate)
            let glyphScale = dropSize / sourceSize
            // The glyph comes in only as its drop leaves the menu for the source (`Fold.glyphFadeIn`): shown from the
            // start, it was a tiny glyph inside the closing panel.
            let glyphFade = min(1.0, max(0.0, (t - Fold.glyphFadeIn.lowerBound) / (Fold.glyphFadeIn.upperBound - Fold.glyphFadeIn.lowerBound)))
            let glyphAlpha = CGFloat(glyphFade * glyphFade * (3.0 - 2.0 * glyphFade))
            for glyph in glyphs {
                glyph.view.alpha = glyphAlpha
                // Its place in the source's glass, relative to the glass's center, scaled with the drop.
                glyph.view.transform = glyph.transform.scaledBy(x: glyphScale, y: glyphScale)
                glyph.view.center = CGPoint(x: dropSize * 0.5 + (glyph.center.x - sourceSize * 0.5) * glyphScale, y: dropSize * 0.5 + (glyph.center.y - target.height * 0.5) * glyphScale)
            }
        }
        apply(0.0)
        self.foldDriver = FoldDriver(handover: Self.foldHandover, update: apply, completion: { [weak self, weak source] in
            apply(Self.foldHandover * 10.0)
            for glyph in glyphs {
                glyph.view.transform = glyph.transform
                glyph.view.center = glyph.center
                glyph.view.alpha = 1.0
            }
            glass.bounds = CGRect(origin: .zero, size: target.size)
            glass.update(size: target.size, cornerRadius: sourceSize * 0.5, isDark: isDark, tintColor: sourceTint, transition: .immediate)
            source?.reclaimGlass()
            self?.foldDriver = nil
            self?.isFolding = false
            self?.finishDismissal()
            completion()
        })
        return true
    }

    private static func glassViews(in view: UIView) -> [UIVisualEffectView] {
        var result: [UIVisualEffectView] = []
        if let effectView = view as? UIVisualEffectView, effectView.effect is UIGlassEffect {
            result.append(effectView)
        }
        for subview in view.subviews {
            result.append(contentsOf: self.glassViews(in: subview))
        }
        return result
    }

    /// Explicit source paths are in source-view bounds coordinates. Otherwise UIKit infers UIButton/glass geometry;
    /// insets describe a cropped source.
    private static func previewParameters(sourceView: UIView, sourceRect: CGRect, sourcePath: UIBezierPath?) -> UIPreviewParameters {
        let parameters = UIPreviewParameters()
        parameters.backgroundColor = .clear
        if let sourcePath {
            parameters.visiblePath = sourcePath
            parameters.shadowPath = sourcePath
        } else if sourceRect != sourceView.bounds {
            parameters.visiblePath = UIBezierPath(rect: sourceRect)
        }
        return parameters
    }

    /// The opening's parameters hold the source's outline at opening, so they are re-resolved from the source as it is
    /// now. An extractable container keeps its own rule: its bounds while the menu is open are not its normal state.
    private func closingParameters(_ parameters: UIPreviewParameters, sourceView: UIView, currentSource: (view: UIView, sourceRect: CGRect, sourcePath: UIBezierPath?)?) -> UIPreviewParameters {
        if let currentSource, currentSource.view === sourceView, !(sourceView is ContextExtractableContainer), !currentSource.sourceRect.isEmpty {
            return Self.previewParameters(sourceView: sourceView, sourceRect: currentSource.sourceRect, sourcePath: currentSource.sourcePath)
        }
        return self.dismissalParameters(parameters)
    }

    private func dismissalParameters(_ parameters: UIPreviewParameters) -> UIPreviewParameters {
        guard let extractable = self.originalSourceView as? ContextExtractableContainer, let sizeAtOpen = self.sourceSizeAtOpen else {
            return parameters
        }
        let normalState = extractable.normalState
        guard normalState.size != sizeAtOpen, normalState.size.width > 0.0, normalState.size.height > 0.0 else {
            return parameters
        }
        let updated = UIPreviewParameters()
        updated.backgroundColor = parameters.backgroundColor
        let path = UIBezierPath(roundedRect: CGRect(origin: CGPoint(), size: normalState.size), cornerRadius: normalState.cornerRadius)
        updated.visiblePath = path
        updated.shadowPath = path
        return updated
    }

    private func makeMenuPreview() -> UITargetedPreview {
        let parameters = UIPreviewParameters()
        parameters.backgroundColor = .clear
        parameters.visiblePath = UIBezierPath(roundedRect: self.backgroundView.bounds, cornerRadius: self.morphCornerRadius)
        return UITargetedPreview(view: self.backgroundView.transitionView, parameters: parameters)
    }

    private func finishDismissal() {
        self.stopDrivingMorphCorners()
        self.sourceVisibilityAssertion = nil
        self.replacementVisibilityAssertion = nil
        self.restoreSourceViews()
        self.backgroundView.alpha = 0.0
        self.menuVisibilityAssertion = nil
        self.morph = nil
        self.sourcePreview = nil
        self.sourceSizeAtOpen = nil
        self.originalSourceView = nil
    }

    private func fadeIn(alongsideAnimations: @escaping () -> Void) {
        self.backgroundView.alpha = 0.0
        UIView.animate(withDuration: 0.2) {
            self.backgroundView.alpha = 1.0
            alongsideAnimations()
        }
    }
}

/// A spring from rest at 1 to 0 (`value(at:)`: the share of the way left), as UIKit's morph channels were fitted:
/// response, damping ratio and an initial velocity in shares of the way per second, positive away from 0.
private struct FoldSpring {
    let response: Double
    let damping: Double
    let velocity: Double

    func value(at t: Double) -> CGFloat {
        let omega = 2.0 * Double.pi / self.response
        let decay = self.damping * omega
        let damped = omega * (1.0 - self.damping * self.damping).squareRoot()
        return CGFloat(exp(-decay * t) * (cos(damped * t) + (decay + self.velocity) / damped * sin(damped * t)))
    }
}

/// Not in Telegram: runs `LensTransitionContainer`'s fold on a display link, the time since its start in, then
/// completes `handover` in. Time is `CACurrentMediaTime`, the clock the rest of the app animates on (a recorder
/// slowing the app's time slows it too).
private final class FoldDriver: NSObject {
    private let handover: Double
    private let update: (Double) -> Void
    private var completion: (() -> Void)?
    private var displayLink: CADisplayLink?
    private let start = CACurrentMediaTime()

    init(handover: Double, update: @escaping (Double) -> Void, completion: @escaping () -> Void) {
        self.handover = handover
        self.update = update
        self.completion = completion
        super.init()
        let displayLink = CADisplayLink(target: self, selector: #selector(self.tick))
        displayLink.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        displayLink.add(to: .main, forMode: .common)
        self.displayLink = displayLink
    }

    @objc private func tick(_ displayLink: CADisplayLink) {
        let t = CACurrentMediaTime() - self.start
        guard t < self.handover else {
            displayLink.invalidate()
            self.displayLink = nil
            let completion = self.completion
            self.completion = nil
            completion?()
            return
        }
        self.update(t)
    }
}

/// Not in Telegram: puts per-corner radii on the shape UIKit's liquid morph draws for the menu. The morph keeps an
/// in-process AnimationKit `MagicMorphLayer` per preview (the menu's is the largest) inside a `MagicMorphView`'s layer:
/// the glass on screen (`CASDFElementLayer`s of a `_GlassGroupView`) follows the view's layer through match animations
/// (`match-corner-radii` among them), the lensing (`LensingSDFLayer`) follows the `MagicMorphLayer`, and the menu's
/// content is a portal clipped by that layer's `clippingLayer`. UIKit animates all three layers' `cornerRadii` (Core
/// Animation's `CACornerRadii`: minXMaxY, maxXMaxY, maxXMinY, minXMinY) with `CAPresentationModifier`s it writes every
/// frame through `setValue:velocity:`, one radius all round, from the source's circle to the previews' radius, so radii
/// set on the layers themselves never showed: the menu kept the top radius all round until UIKit handed it back, then
/// its bottom corners jumped. Those modifiers get a subclass whose setters keep UIKit's radius on the top corners and
/// scale the bottom ones by bottom / top, so the shape still starts from and closes into the source's circle (radii
/// past half a side are drawn as that half); the layers' own values get the same, as they show for a frame after UIKit
/// removes its modifiers and before it hands the view back. Measured on the iOS 27.1 simulator.
private final class MorphCornerDriver: NSObject {
    private weak var window: UIWindow?
    private let bottomScale: CGFloat
    private var applied: (() -> Void)?
    private var displayLink: CADisplayLink?
    private weak var lensingLayer: CALayer?
    private let start = CACurrentMediaTime()

    /// UIKit reports a morph complete about 1.3 s after an opening starts and 1.6 s after a close.
    private static let maximumDuration: Double = 2.5

    init(window: UIWindow, top: CGFloat, bottom: CGFloat, applied: @escaping () -> Void) {
        self.window = window
        self.bottomScale = top > 0.0 ? bottom / top : 1.0
        self.applied = applied
        super.init()
        let displayLink = CADisplayLink(target: self, selector: #selector(self.tick))
        displayLink.add(to: .main, forMode: .common)
        self.displayLink = displayLink
        self.tick()
    }

    func stop() {
        self.displayLink?.invalidate()
        self.displayLink = nil
    }

    @objc private func tick() {
        guard CACurrentMediaTime() - self.start < Self.maximumDuration, let window = self.window else {
            self.stop()
            return
        }
        if self.lensingLayer == nil {
            self.lensingLayer = Self.find(in: window.layer, depth: 0)
        }
        guard let lensingLayer = self.lensingLayer else { return }
        var shape: CALayer?
        var largest: CGFloat = 0.0
        for element in lensingLayer.sublayers ?? [] {
            guard let animation = element.animation(forKey: "match-corner-radii"),
                  let source = animation.value(forKey: "sourceLayer") as? CALayer else { continue }
            let area = source.bounds.width * source.bounds.height
            if area > largest {
                largest = area
                shape = source
            }
        }
        guard let shape else {
            // Not this morph's yet (one left from another menu, or UIKit hasn't matched its elements): look again.
            self.lensingLayer = nil
            return
        }
        var layers = [shape]
        // The glass the morph shows follows the layer of the view hosting `MagicMorphLayer`.
        if let hostLayer = shape.superlayer, let host = hostLayer.delegate, NSStringFromClass(type(of: host)).hasSuffix("MagicMorphView") {
            layers.append(hostLayer)
        }
        if let ivar = class_getInstanceVariable(type(of: shape), "clippingLayer"), let clippingLayer = object_getIvar(shape, ivar) as? CALayer {
            layers.append(clippingLayer)
        }
        var reshaped = false
        for layer in layers {
            // What shows once UIKit removes its modifiers, a frame before it hands the view back.
            CornerRadiiModifier.reshapeModelValue(of: layer, bottomScale: self.bottomScale)
            for modifier in (layer.value(forKey: "presentationModifiers") as? [NSObject]) ?? [] {
                guard modifier.value(forKey: "keyPath") as? String == "cornerRadii" else { continue }
                if CornerRadiiModifier.reshape(modifier, bottomScale: self.bottomScale) {
                    reshaped = true
                }
            }
        }
        // UIKit adds its modifiers on the morph's first frames.
        guard reshaped else { return }
        if let applied = self.applied {
            self.applied = nil
            applied()
        }
    }

    private static func find(in layer: CALayer, depth: Int) -> CALayer? {
        if NSStringFromClass(type(of: layer)).hasSuffix("LensingSDFLayer") {
            return layer
        }
        guard depth < 12 else { return nil }
        for sublayer in layer.sublayers ?? [] {
            if let found = self.find(in: sublayer, depth: depth + 1) {
                return found
            }
        }
        return nil
    }
}

/// The `CAPresentationModifier` subclass `MorphCornerDriver` gives UIKit's corner radii modifiers: each value (and
/// velocity) UIKit sets is taken from its top corners (minXMinY) and set with the bottom ones scaled, so setting a value
/// twice changes nothing.
private enum CornerRadiiModifier {
    private static var bottomScaleKey: UInt8 = 0
    private static let setValueSelector = NSSelectorFromString("setValue:")
    private static let setValueVelocitySelector = NSSelectorFromString("setValue:velocity:")

    private static func bottomScale(of modifier: AnyObject) -> CGFloat {
        return (objc_getAssociatedObject(modifier, &bottomScaleKey) as? NSNumber).map { CGFloat($0.doubleValue) } ?? 1.0
    }

    private static let subclass: AnyClass? = {
        guard let base = NSClassFromString("CAPresentationModifier"),
              let method = class_getInstanceMethod(base, setValueSelector) else { return nil }
        let name = "ContextMenuCornerRadiiPresentationModifier"
        if let existing = NSClassFromString(name) {
            return existing
        }
        guard let velocityMethod = class_getInstanceMethod(base, setValueVelocitySelector),
              let subclass = objc_allocateClassPair(base, name, 0) else { return nil }
        typealias SetValue = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
        let superSetValue = unsafeBitCast(method_getImplementation(method), to: SetValue.self)
        let selector = setValueSelector
        let block: @convention(block) (AnyObject, AnyObject?) -> Void = { modifier, value in
            let scale = bottomScale(of: modifier)
            superSetValue(modifier, selector, reshaped(value, bottomScale: scale) ?? value)
        }
        class_addMethod(subclass, setValueSelector, imp_implementationWithBlock(block), method_getTypeEncoding(method))
        // UIKit's in-process animator writes through this one, every frame.
        typealias SetValueVelocity = @convention(c) (AnyObject, Selector, AnyObject?, AnyObject?) -> Void
        let superSetValueVelocity = unsafeBitCast(method_getImplementation(velocityMethod), to: SetValueVelocity.self)
        let velocitySelector = setValueVelocitySelector
        let velocityBlock: @convention(block) (AnyObject, AnyObject?, AnyObject?) -> Void = { modifier, value, velocity in
            let scale = bottomScale(of: modifier)
            superSetValueVelocity(modifier, velocitySelector, reshaped(value, bottomScale: scale) ?? value, reshaped(velocity, bottomScale: scale) ?? velocity)
        }
        class_addMethod(subclass, setValueVelocitySelector, imp_implementationWithBlock(velocityBlock), method_getTypeEncoding(velocityMethod))
        objc_registerClassPair(subclass)
        return subclass
    }()

    /// Turns `modifier` into the subclass (once) and reshapes its current value; false if it can't.
    static func reshape(_ modifier: NSObject, bottomScale: CGFloat) -> Bool {
        guard let subclass else { return false }
        objc_setAssociatedObject(modifier, &bottomScaleKey, NSNumber(value: Double(bottomScale)), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        if type(of: modifier) !== subclass {
            guard class_getSuperclass(subclass) === object_getClass(modifier) else { return false }
            object_setClass(modifier, subclass)
            modifier.perform(setValueSelector, with: modifier.value(forKey: "value"))
        }
        return true
    }

    static func reshapeModelValue(of layer: CALayer, bottomScale: CGFloat) {
        guard let value = layer.value(forKey: "cornerRadii") as? NSValue, let reshaped = self.reshaped(value, bottomScale: bottomScale), !reshaped.isEqual(value) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.setValue(reshaped, forKey: "cornerRadii")
        CATransaction.commit()
    }

    private static func reshaped(_ value: AnyObject?, bottomScale: CGFloat) -> NSValue? {
        guard let value = value as? NSValue else { return nil }
        var size = 0
        NSGetSizeAndAlignment(value.objCType, &size, nil)
        guard size == 64 else { return nil }
        var radii = [CGSize](repeating: .zero, count: 4)
        radii.withUnsafeMutableBytes { value.getValue($0.baseAddress!, size: 64) }
        let top = radii[3]
        let bottom = CGSize(width: top.width * bottomScale, height: top.height * bottomScale)
        radii = [bottom, bottom, top, top]
        return radii.withUnsafeBytes { NSValue(bytes: $0.baseAddress!, objCType: value.objCType) }
    }
}
