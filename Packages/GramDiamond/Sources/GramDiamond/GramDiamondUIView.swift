#if os(iOS)
import UIKit
import MetalKit

/// The stone as a plain UIKit view, for hosts that move it every frame from UIKit (the Wallet card,
/// the chat's transfer card, the island): the same Metal view, renderer, `.pressToGrow` recognizer
/// and haptics as `GramDiamondView`, set through properties instead of a SwiftUI body, so changing
/// the style per frame (its yaw offset and tilt follow the device) costs no SwiftUI update.
///
/// SwiftUI's environment is replaced by properties: `lightBackground` (the color scheme), and the
/// scene phase by the app's active state, observed here.
public final class GramDiamondUIView: UIView {
    private let controller = DiamondViewController()
    private let metalView: MTKView

    public var style: DiamondStyle { didSet { if style != oldValue { update() } } }
    public var pose: DiamondPose? { didSet { controller.pose = pose; update() } }
    public var refractionSource: DiamondRefractionSource? { didSet { if refractionSource != oldValue { update() } } }
    public var refractionStrength: Float = 0 { didSet { if refractionStrength != oldValue { update() } } }
    public var interactionScale: Float = 1 { didSet { if interactionScale != oldValue { update() } } }
    /// The dark palette's stars when false (`colorScheme == .dark` in SwiftUI).
    public var lightBackground = false { didSet { if lightBackground != oldValue { update() } } }
    public var compositingFilter: DiamondCompositingFilter? {
        didSet { metalView.layer.compositingFilter = compositingFilter?.rawValue }
    }
    /// With the HDR target (see `init`), how far highlights go above SDR white.
    public var highlightBoost: Float = 0.4 { didSet { applyBoost() } }
    public var highlightBoostWhileGrownOnly = false { didSet { applyBoost() } }
    public var onPressChanged: ((Bool) -> Void)? { didSet { controller.onPressChanged = onPressChanged } }
    public var frameObserver: ((Float) -> Void)? { didSet { update() } }
    /// Holds the stone on its current frame.
    public var playbackPaused = false { didSet { if playbackPaused != oldValue { update() } } }
    /// Off while the host is gone or covered (`onDisappear` in SwiftUI): pauses and drops a press.
    public var isVisible = true {
        didSet {
            guard isVisible != oldValue else { return }
            if !isVisible { disappear() }
            update()
        }
    }

    public let highDynamicRange: Bool
    private var isAppActive = UIApplication.shared.applicationState == .active

    /// The touchable press recognizer (`.pressToGrow`), for hosts whose own gestures should wait
    /// for it (Telegram's card pan `require(toFail:)`s the stone's press).
    public var pressRecognizer: UIGestureRecognizer { controller.pressRecognizer }

    public init(style: DiamondStyle, highDynamicRange: Bool = false) {
        self.style = style
        self.highDynamicRange = highDynamicRange
        metalView = controller.makeView(highDynamicRange: highDynamicRange)
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        metalView.addGestureRecognizer(controller.pressRecognizer)
        addSubview(metalView)
        isAccessibilityElement = true
        accessibilityLabel = "\(style.appearance.title) 3D diamond"
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(appStateChanged), name: UIApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(appStateChanged), name: UIApplication.willResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(reduceMotionChanged), name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        update()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        metalView.isPaused = true
        metalView.delegate = nil
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        if metalView.frame != bounds { metalView.frame = bounds }
    }

    /// Replays the entrance (a new `resetID` in SwiftUI).
    public func reset() {
        controller.renderer?.resetAnimation()
        controller.redrawIfPaused()
    }

    /// Spins the stone as a tap would (a `spinTrigger` change in SwiftUI).
    public func spin() {
        _ = controller.renderer?.externalTapSpin(at: CACurrentMediaTime())
        controller.redrawIfPaused()
    }

    /// The renderer's motion, for hosts that need the grown state between frames.
    public var heldProgress: Float { pose?.heldProgress ?? 0 }

    @objc private func appStateChanged(_ note: Notification) {
        isAppActive = note.name == UIApplication.didBecomeActiveNotification
        if !isAppActive { cancelInteraction() }
        update()
    }

    @objc private func reduceMotionChanged() { update() }

    private func applyBoost() {
        controller.renderer?.highlightBoost = highDynamicRange ? highlightBoost : 0
        controller.renderer?.highlightBoostWhileGrownOnly = highlightBoostWhileGrownOnly
    }

    private func disappear() {
        metalView.isPaused = true
        controller.renderer?.resetClock()
        cancelInteraction()
    }

    private func cancelInteraction() {
        if controller.renderer?.motion.isDragging == true {
            controller.renderer?.motion.end(at: CACurrentMediaTime(), cancelled: true)
            onPressChanged?(false)
        }
    }

    private func update() {
        let active = isAppActive && isVisible
        controller.pressRecognizer.isEnabled = style.interaction == .pressToGrow && active
        controller.pressRecognizer.hitDiameter = CGFloat(style.hitDiameter)
        applyBoost()
        controller.update(style: style, active: active, reduceMotion: UIAccessibility.isReduceMotionEnabled,
                          lightBackground: lightBackground, playbackPaused: playbackPaused,
                          frameObserver: frameObserver, refractionSource: refractionSource,
                          refractionStrength: refractionStrength, interactionScale: interactionScale)
    }
}
#endif
