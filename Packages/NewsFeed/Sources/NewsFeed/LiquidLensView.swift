import Foundation
import UIKit
import Display

// Ported from Telegram-iOS `submodules/TelegramUI/Components/LiquidLens` (`LiquidLensView`, its
// `.externalContainer` kind on iOS 26): the selection "blob" of the tab bar is UIKit's own private
// `_UILiquidLensView`, the view the system tab bar draws its selection with — it lifts and wobbles under the
// finger and flows between tabs. `ComponentTransition` → Display's `ContainedViewLayoutTransition`;
// `GlassBackgroundView` → a native `UIGlassEffect` view (Telegram's panel tint, white 0.1).

/// The gray pill under the selected tab at rest: a light blur stripped to its backdrop, recolored by a color
/// matrix (Telegram's `RestingBackgroundView`).
private final class RestingBackgroundView: UIVisualEffectView {
    var isDark: Bool?

    static func colorMatrix(isDark: Bool) -> [Float32] {
        if isDark {
            return [1.082, -0.113, -0.011, 0.0, 0.135, -0.034, 1.003, -0.011, 0.0, 0.135, -0.034, -0.113, 1.105, 0.0, 0.135, 0.0, 0.0, 0.0, 1.0, 0.0]
        } else {
            return [1.185, -0.05, -0.005, 0.0, -0.2, -0.015, 1.15, -0.005, 0.0, -0.2, -0.015, -0.05, 1.195, 0.0, -0.2, 0.0, 0.0, 0.0, 1.0, 0.0]
        }
    }

    init() {
        let effect = UIBlurEffect(style: .light)
        super.init(effect: effect)

        for subview in self.subviews {
            if subview.description.contains("VisualEffectSubview") {
                subview.isHidden = true
            }
        }

        self.clipsToBounds = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(isDark: Bool) {
        if self.isDark == isDark {
            return
        }
        self.isDark = isDark

        if let sublayer = self.layer.sublayers?[0], let _ = sublayer.filters {
            sublayer.backgroundColor = nil
            sublayer.isOpaque = false

            if let classValue = NSClassFromString("CAFilter") as AnyObject as? NSObjectProtocol {
                let makeSelector = NSSelectorFromString("filterWithName:")
                let filter = classValue.perform(makeSelector, with: "colorMatrix").takeUnretainedValue() as? NSObject

                if let filter {
                    var matrix: [Float32] = RestingBackgroundView.colorMatrix(isDark: isDark)
                    filter.setValue(NSValue(bytes: &matrix, objCType: "{CAColorMatrix=ffffffffffffffffffff}"), forKey: "inputColorMatrix")
                    sublayer.filters = [filter]
                    sublayer.setValue(1.0, forKey: "scale")
                }
            }
        }
    }
}

final class LiquidLensView: UIView {
    private struct Params: Equatable {
        var size: CGSize
        var selectionOrigin: CGPoint
        var selectionSize: CGSize
        var inset: CGFloat
        var liftedInset: CGFloat
        var isDark: Bool
        var isLifted: Bool
        var isCollapsed: Bool
    }

    private struct LensParams: Equatable {
        var baseFrame: CGRect
        var inset: CGFloat
        var liftedInset: CGFloat
        var isLifted: Bool
    }

    private let containerView: UIView
    /// The tabs' glass (Telegram's `GlassBackgroundView`, the panel tint, interactive).
    private let backgroundView: UIVisualEffectView
    private let genericBackgroundContainer: UIView
    private var lensView: UIView?
    private let liftedContainerView: UIView
    let contentView: UIView
    private let restingBackgroundView: RestingBackgroundView

    /// The selected tabs' copies (tinted) go here: the lens shows them through itself, magnified when lifted.
    var selectedContentView: UIView {
        return self.liftedContainerView
    }

    private var params: Params?
    private var appliedLensParams: LensParams?
    private var isApplyingLensParams: Bool = false
    private var pendingLensParams: LensParams?

    private var liftedDisplayLink: SharedDisplayLinkDriver.Link?

    override init(frame: CGRect) {
        self.containerView = UIView()
        self.genericBackgroundContainer = UIView()

        let glassEffect = UIGlassEffect(style: .regular)
        glassEffect.tintColor = UIColor(white: 1.0, alpha: 0.1)
        glassEffect.isInteractive = true
        self.backgroundView = UIVisualEffectView(effect: glassEffect)
        self.backgroundView.cornerConfiguration = .capsule()

        self.contentView = UIView()
        self.liftedContainerView = UIView()
        self.restingBackgroundView = RestingBackgroundView()

        super.init(frame: frame)

        self.addSubview(self.genericBackgroundContainer)
        self.genericBackgroundContainer.addSubview(self.backgroundView)
        self.backgroundView.contentView.addSubview(self.containerView)
        self.containerView.isUserInteractionEnabled = false

        if let viewClass = NSClassFromString("_UILiquidLensView") as AnyObject as? NSObjectProtocol {
            let allocSelector = NSSelectorFromString("alloc")
            let initSelector = NSSelectorFromString("initWithRestingBackground:")
            let objcAlloc = viewClass.perform(allocSelector).takeUnretainedValue()
            let instance = objcAlloc.perform(initSelector, with: UIView()).takeUnretainedValue()
            self.lensView = instance as? UIView
        }

        if let lensView = self.lensView {
            self.genericBackgroundContainer.layer.zPosition = 1
            lensView.layer.zPosition = 10.0

            self.liftedContainerView.addSubview(self.restingBackgroundView)

            self.containerView.addSubview(self.liftedContainerView)
            self.containerView.addSubview(lensView)
            self.containerView.addSubview(self.contentView)

            lensView.perform(NSSelectorFromString("setLiftedContainerView:"), with: self.genericBackgroundContainer)
            lensView.perform(NSSelectorFromString("setLiftedContentView:"), with: self.liftedContainerView)
            lensView.perform(NSSelectorFromString("setOverridePunchoutView:"), with: self.contentView)

            do {
                let selector = NSSelectorFromString("setLiftedContentMode:")
                if let method = lensView.method(for: selector) {
                    typealias ObjCMethod = @convention(c) (AnyObject, Selector, Int32) -> Void
                    let function = unsafeBitCast(method, to: ObjCMethod.self)
                    function(lensView, selector, 1)
                }
            }

            do {
                let selector = NSSelectorFromString("setStyle:")
                if let method = lensView.method(for: selector) {
                    typealias ObjCMethod = @convention(c) (AnyObject, Selector, Int32) -> Void
                    let function = unsafeBitCast(method, to: ObjCMethod.self)
                    function(lensView, selector, 1)
                }
            }

            do {
                let selector = NSSelectorFromString("setWarpsContentBelow:")
                if let method = lensView.method(for: selector) {
                    typealias ObjCMethod = @convention(c) (AnyObject, Selector, Bool) -> Void
                    let function = unsafeBitCast(method, to: ObjCMethod.self)
                    function(lensView, selector, true)
                }
            }

            lensView.setValue(UIColor(white: 0.0, alpha: 0.1), forKey: "restingBackgroundColor")
        } else {
            // No lens (a future UIKit without the class): content on the glass, the selection unmarked.
            self.containerView.addSubview(self.liftedContainerView)
            self.containerView.addSubview(self.contentView)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(size: CGSize, selectionOrigin: CGPoint, selectionSize: CGSize, inset: CGFloat, liftedInset: CGFloat = 4.0, isDark: Bool, isLifted: Bool, isCollapsed: Bool = false, transition: ContainedViewLayoutTransition) {
        let params = Params(size: size, selectionOrigin: selectionOrigin, selectionSize: selectionSize, inset: inset, liftedInset: liftedInset, isDark: isDark, isLifted: isLifted, isCollapsed: isCollapsed)
        if self.params == params {
            return
        }
        self.update(params: params, transition: transition)
    }

    private func updateLens(params: LensParams, transition: ContainedViewLayoutTransition) {
        guard let lensView = self.lensView else {
            return
        }

        if self.isApplyingLensParams {
            self.pendingLensParams = params
            return
        }
        self.isApplyingLensParams = true
        let previousParams = self.appliedLensParams
        self.appliedLensParams = params

        if previousParams?.isLifted != params.isLifted {
            let selector = NSSelectorFromString("setLifted:animated:alongsideAnimations:completion:")
            var shouldScheduleUpdate = false
            var didProcessUpdate = false
            self.pendingLensParams = params
            if let method = lensView.method(for: selector) {
                typealias ObjCMethod = @convention(c) (AnyObject, Selector, Bool, Bool, @escaping () -> Void, (() -> Void)?) -> Void
                let function = unsafeBitCast(method, to: ObjCMethod.self)
                function(lensView, selector, params.isLifted, transition.isAnimated, { [weak self] in
                    guard let self else {
                        return
                    }
                    let liftedInset: CGFloat = params.isLifted ? params.liftedInset : (-params.inset)
                    lensView.bounds = CGRect(origin: CGPoint(), size: CGSize(width: params.baseFrame.width + liftedInset * 2.0, height: params.baseFrame.height + liftedInset * 2.0))
                    didProcessUpdate = true
                    if shouldScheduleUpdate {
                        DispatchQueue.main.async { [weak self] in
                            guard let self, let pendingLensParams = self.pendingLensParams else {
                                return
                            }
                            self.isApplyingLensParams = false
                            self.pendingLensParams = nil
                            self.updateLens(params: pendingLensParams, transition: transition)
                        }
                    }
                }, nil)
            }
            if didProcessUpdate {
                transition.animateView {
                    lensView.center = CGPoint(x: params.baseFrame.midX, y: params.baseFrame.midY)
                }
                self.pendingLensParams = nil
                self.isApplyingLensParams = false
            } else {
                shouldScheduleUpdate = true
            }
        } else {
            let liftedInset: CGFloat = params.isLifted ? params.liftedInset : (-params.inset)
            let lensBounds = CGRect(origin: CGPoint(), size: CGSize(width: params.baseFrame.width + liftedInset * 2.0, height: params.baseFrame.height + liftedInset * 2.0))
            let lensCenter = CGPoint(x: params.baseFrame.midX, y: params.baseFrame.midY)

            let previousBounds: CGRect = lensView.bounds
            transition.animateView {
                lensView.bounds = lensBounds
            }
            lensView.layer.removeAllAnimations()
            lensView.bounds = lensBounds

            transition.updatePosition(layer: lensView.layer, position: lensCenter)
            // Telegram: "No idea why" — the lens grows from its left edge otherwise.
            transition.animatePosition(layer: lensView.layer, from: CGPoint(x: (lensBounds.width - previousBounds.width) * 0.5, y: 0.0), to: CGPoint(), additive: true)

            self.isApplyingLensParams = false
        }
    }

    /// Without this, the lens doesn't update its bouncing animations unless it's being moved.
    private func updateLiftedLensPosition() {
        if self.isApplyingLensParams {
            return
        }
        guard let lensView = self.lensView, let params = self.appliedLensParams else {
            return
        }
        lensView.center = CGPoint(x: params.baseFrame.midX, y: params.baseFrame.midY)
    }

    private func update(params: Params, transition: ContainedViewLayoutTransition) {
        let isFirstTime = self.params == nil
        let transition: ContainedViewLayoutTransition = isFirstTime ? .immediate : transition

        self.params = params

        transition.updateFrame(view: self.containerView, frame: CGRect(origin: CGPoint(), size: params.size))
        transition.updateFrame(view: self.genericBackgroundContainer, frame: CGRect(origin: CGPoint(), size: params.size))
        // The glass shape follows the frame inside the transition's animation, so collapsing morphs the capsule
        // into the circle (`cornerConfiguration` is a capsule at any size).
        transition.updateFrame(view: self.backgroundView, frame: CGRect(origin: CGPoint(), size: params.size))
        self.backgroundView.overrideUserInterfaceStyle = params.isDark ? .dark : .light

        if self.contentView.bounds.size != params.size {
            let cornerRadius = params.size.height * 0.5
            self.contentView.clipsToBounds = true
            transition.updateFrame(view: self.contentView, frame: CGRect(origin: CGPoint(), size: params.size), completion: { [weak self] completed in
                guard let self, completed else {
                    return
                }
                self.contentView.clipsToBounds = false
            })
            transition.updateCornerRadius(layer: self.contentView.layer, cornerRadius: cornerRadius)

            self.liftedContainerView.clipsToBounds = true
            transition.updateFrame(view: self.liftedContainerView, frame: CGRect(origin: CGPoint(), size: params.size), completion: { [weak self] completed in
                guard let self, completed else {
                    return
                }
                self.liftedContainerView.clipsToBounds = false
            })
            transition.updateCornerRadius(layer: self.liftedContainerView.layer, cornerRadius: cornerRadius)
        }

        let baseLensFrame = CGRect(origin: params.selectionOrigin, size: params.selectionSize)
        self.updateLens(params: LensParams(baseFrame: baseLensFrame, inset: params.inset, liftedInset: params.liftedInset, isLifted: params.isLifted), transition: transition)

        transition.updateFrame(view: self.restingBackgroundView, frame: CGRect(origin: CGPoint(), size: params.size))
        self.restingBackgroundView.update(isDark: params.isDark)
        transition.updateAlpha(layer: self.restingBackgroundView.layer, alpha: (params.isLifted || params.isCollapsed) ? 0.0 : 1.0)

        if params.isLifted {
            if self.liftedDisplayLink == nil {
                self.liftedDisplayLink = SharedDisplayLinkDriver.shared.add(framesPerSecond: .max, { [weak self] _ in
                    self?.updateLiftedLensPosition()
                })
            }
        } else if let liftedDisplayLink = self.liftedDisplayLink {
            self.liftedDisplayLink = nil
            liftedDisplayLink.invalidate()
        }
    }
}

/// Telegram's `TabSelectionRecognizer`: begins on touch down (the lens lifts at once), reports the finger's
/// travel, ends on lift.
final class TabSelectionRecognizer: UIGestureRecognizer {
    private var initialLocation: CGPoint?
    private var currentLocation: CGPoint?

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)

        self.delaysTouchesBegan = false
        self.delaysTouchesEnded = false
    }

    override func reset() {
        super.reset()

        self.initialLocation = nil
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)

        if self.initialLocation == nil {
            self.initialLocation = touches.first?.location(in: self.view)
        }
        self.currentLocation = self.initialLocation

        self.state = .began
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)

        self.state = .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)

        self.state = .cancelled
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)

        self.currentLocation = touches.first?.location(in: self.view)

        self.state = .changed
    }

    func translation(in: UIView?) -> CGPoint {
        if let initialLocation = self.initialLocation, let currentLocation = self.currentLocation {
            return CGPoint(x: currentLocation.x - initialLocation.x, y: currentLocation.y - initialLocation.y)
        }
        return CGPoint()
    }
}
