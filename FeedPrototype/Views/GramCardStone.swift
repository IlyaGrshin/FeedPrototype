import GramDiamond
import SwiftUI
import UIKit

/// The $GRAM card's icon: the live Metal stone instead of Gram's flat badge, a little smaller than the
/// badge's 40pt circle (34pt wide, no disc behind it), and as interactive as the transfer card's: a touch
/// grows it from its left point (toward the name, not past the screen's edge), dragging
/// turns it, quick taps spin it up. The view is larger
/// than the stone so the grown stone and its sparkles aren't clipped; the card centers it on the icon's place
/// and keeps it while it shows Gram. Only the stone takes touches; around it they reach the card. Like the
/// send sheet's stone over its amount, it refracts what's behind it (`DiamondRefractionSource.color`): a
/// snapshot of the card's content under the view (name, ticker, the price the grown stone reaches), retaken while it's
/// held, as the price moves under it.
@MainActor
enum GramCardStone {
    /// The stone's width facing the viewer (it narrows as it turns).
    private static let widthPoints: Float = 34
    /// Room for the grown stone (75pt right of the icon's left edge) and its sparkles, around the icon's center.
    private static let viewSize: CGFloat = 170
    private static let hitDiameter: CGFloat = 52

    private static let style: DiamondStyle = {
        var style = DiamondStyle()
        style.appearance = .blue
        style.animationMode = .entrance
        style.widthPoints = widthPoints
        // On the feed's white the stars behind the stone read as specks; its own sparkles stay.
        style.backgroundStars = false
        style.steadyStars = false
        // The transfer card's press, anchored at the stone's left point: its center moves right by half the
        // stone's width per unit of growth and stays at its height.
        style.interaction = .pressToGrow
        style.dragGrow = 2.2
        style.growShiftX = 17
        style.growDamping = 0.62
        style.releaseDecay = 1.1
        style.hitDiameter = Float(hitDiameter)
        style.maxReleaseSpin = 16
        style.tapSpinStep = 5
        style.topSpinCoast = 2.5
        return style
    }()

    static func makeView() -> UIView {
        StoneView()
    }

    private final class StoneView: UIView {
        /// Held: a hosted view doesn't keep its controller alive.
        private var hostingController: UIHostingController<AnyView>?
        /// The pans above it (the list's, the sheet's) switched off while the stone is held, so a drag turns
        /// the stone instead of scrolling the results or moving the sheet.
        private var pausedPans: [UIGestureRecognizer] = []
        private var backdrop: DiamondRefractionSource?
        /// Retakes the backdrop while the stone is held.
        private var backdropTimer: Timer?

        init() {
            super.init(frame: CGRect(x: 0, y: 0, width: GramCardStone.viewSize, height: GramCardStone.viewSize))
            isAccessibilityElement = false
            let host = UIHostingController(rootView: rootView)
            host.view.backgroundColor = .clear
            host.sizingOptions = []
            host.safeAreaRegions = []
            host.view.frame = bounds
            host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addSubview(host.view)
            hostingController = host
        }

        required init?(coder: NSCoder) { fatalError() }

        private var rootView: AnyView {
            var diamond = GramDiamondView(style: GramCardStone.style)
            diamond.refractionSource = backdrop
            diamond.refractionStrength = 1
            diamond.onPressChanged = { [weak self] isPressed in self?.setPressed(isPressed) }
            // A hosting controller outside the app's SwiftUI hierarchy doesn't get the scene's phase, and the
            // stone only draws while it's `.active`.
            return AnyView(diamond.environment(\.scenePhase, .active))
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else {
                backdropTimer?.invalidate()
                backdropTimer = nil
                return
            }
            // Once the card around it has laid out and drawn its price.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.refreshBackdrop()
            }
        }

        /// The card's content under the view, transparent around it as the send sheet's amount is (filled
        /// white, the backdrop turned the whole stone near black), without the stone: each of the card's other
        /// views under it is drawn as it is on screen (`drawHierarchy(afterScreenUpdates: false)`, which leaves
        /// their layers alone). It was the card's `layer.render(in:)` with the stone hidden for the call: that drew
        /// neither the hosted SwiftUI price nor the name nodes on the simulator, and on the iPhone, now and then
        /// while the stone was held (when a retake met the price's digit roll), the price and change lines jumped
        /// ~12pt down for a few frames.
        @objc private func refreshBackdrop() {
            guard let container = superview, let window, bounds.width > 0 else { return }
            let region = frame
            let format = UIGraphicsImageRendererFormat()
            format.scale = window.screen.scale
            format.opaque = false
            let image = UIGraphicsImageRenderer(size: region.size, format: format).image { _ in
                for view in container.subviews where view !== self && !view.isHidden && view.alpha > 0.0 && view.frame.intersects(region) {
                    view.drawHierarchy(in: view.frame.offsetBy(dx: -region.minX, dy: -region.minY), afterScreenUpdates: false)
                }
            }
            // In points around the scene's center, which is the view's.
            let rect = CGRect(x: -bounds.width / 2, y: -bounds.height / 2, width: bounds.width, height: bounds.height)
            guard let cgImage = image.cgImage, let source = DiamondRefractionSource(image: cgImage, rect: rect, mode: .color) else { return }
            backdrop = source
            hostingController?.rootView = rootView
        }

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            guard hypot(point.x - bounds.midX, point.y - bounds.midY) <= GramCardStone.hitDiameter / 2 else { return nil }
            return super.hitTest(point, with: event)
        }

        func setPressed(_ isPressed: Bool) {
            backdropTimer?.invalidate()
            backdropTimer = nil
            if isPressed {
                // The price under the grown stone changes about once a second.
                refreshBackdrop()
                backdropTimer = Timer.scheduledTimer(timeInterval: 1, target: self, selector: #selector(refreshBackdrop), userInfo: nil, repeats: true)
            }
            if isPressed {
                guard pausedPans.isEmpty else { return }
                var ancestor = superview
                while let view = ancestor {
                    for recognizer in view.gestureRecognizers ?? [] where recognizer is UIPanGestureRecognizer && recognizer.isEnabled {
                        recognizer.isEnabled = false
                        pausedPans.append(recognizer)
                    }
                    ancestor = view.superview
                }
            } else {
                for recognizer in pausedPans { recognizer.isEnabled = true }
                pausedPans.removeAll()
            }
        }
    }
}
