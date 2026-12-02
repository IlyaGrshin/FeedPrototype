import Display
import UIKit

/// The shockwave that shows the feed's new mix, ported from Telegram's `SpaceWarpNodeImpl` (`SpaceWarpView`,
/// played when stars land on a post), iOS 26 path: a `CABackdropLayer` over the whole window samples the live
/// screen, and its container's private `displacementMap` filter bends it by a small map (≤128 px) from Telegram's
/// `rippleOffset`; a radial white gradient lights the wavefront, and a black frame with the display's corner
/// radius hides what the bend pulls in past the screen's corners. Everything under it stays live and keeps its
/// touches; the view removes itself once the wave has crossed the screen.
///
/// Not as Telegram: it recomputes the map on the main thread every frame, but here the feed refreshes under the
/// wave, and every frame the main thread spent on that (the new posts' layout and drawing, 30–60 ms now and then
/// on the simulator) the wave stood still. So all its frames are computed up front off the main thread and the
/// render server plays them (the map as a discrete `contents` keyframe animation, the light as keyframes too).
@MainActor
enum NewsFeedRipple {
    /// Runs the wave out of `source`'s center over its window. `onReach` comes when the front passes the bottom
    /// of `target` (below the origin), `completion` once the wave is gone; with Reduce Motion, or with `source`
    /// out of a window, both come at once.
    static func trigger(from source: UIView, reaching target: UIView, onReach: @escaping @MainActor () -> Void, completion: @escaping @MainActor () -> Void) {
        guard !UIAccessibility.isReduceMotionEnabled, let window = source.window else {
            onReach()
            completion()
            return
        }
        let origin = source.convert(CGPoint(x: source.bounds.midX, y: source.bounds.midY), to: window)
        let reachDistance = max(0, target.convert(target.bounds, to: window).maxY - origin.y)
        let view = NewsFeedRippleView(frame: window.bounds, origin: origin)
        view.onReach = (reachDistance, onReach)
        view.completion = completion
        window.addSubview(view)
        view.start()
    }

    /// Renders ahead what the first wave would otherwise render as it starts.
    static func prepare(in view: UIView) {
        guard let screen = view.window?.screen else { return }
        _ = NewsFeedRippleView.cornerOverlay(radius: view.displayCornerRadius, scale: screen.scale)
    }
}

private final class NewsFeedRippleView: UIView {
    /// Telegram's iOS 26 values (`SpaceWarpNodeImpl.update`, `RippleParams`).
    private enum Ripple {
        static let amplitude: Float = 30
        static let frequency: Float = 15
        static let decay: Float = 5.5
        static let speed: Float = 1400
        /// Damped near the origin, from 0.3 at it to 1 at this distance.
        static let nearRadius: Float = 60
        static let minScale: Float = 0.3
    }
    /// The map's ±1 range in points (`displacementMapAmount`).
    private static let displacementAmount: Float = 32
    private static let cornerOverlayInset: CGFloat = 48
    /// The wave's animations ask for the display's full rate. On the simulator the render server otherwise drew
    /// at 60 Hz and switched to ~120 whenever the app committed (the feed refreshing under the wave), and the two
    /// modes put a frame's content ~11 ms behind and 2–15 ms ahead of the moment it reached the screen: a
    /// recording, timed by that moment, showed the wave jumping at every switch.
    private static let frameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
    private nonisolated static let mapColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    var onReach: (distance: CGFloat, action: @MainActor () -> Void)?
    var completion: (@MainActor () -> Void)?

    private let origin: CGPoint
    private let transformContainer = CALayer()
    private let backdrop: CALayer? = (NSClassFromString("CABackdropLayer") as? CALayer.Type)?.init()
    private let displacementMap = CALayer()
    private let cornerOverlay = CALayer()
    private let gradient = CAGradientLayer()

    private var startTime: CFTimeInterval = 0
    private var map = Map(width: 0, height: 0, arrival: [], pushX: [], pushY: [])

    /// Per map pixel, fixed for the wave: when the front arrives (distance / speed) and the push direction,
    /// damped near the origin and over `displacementAmount`. Only the swing in time differs between frames.
    private struct Map: Sendable {
        let width: Int
        let height: Int
        let arrival: [Float]
        let pushX: [Float]
        let pushY: [Float]
    }

    /// The map's frames, made off the main thread (a `CGImage` is immutable).
    private struct Frames: @unchecked Sendable {
        let images: [CGImage]
    }

    /// How long the wave runs: Telegram ends the shockwave once it could have reached a corner √2 · the longer
    /// side away.
    private var lifetime: CFTimeInterval {
        Double(max(bounds.width, bounds.height)) * 2.0.squareRoot() / Double(Ripple.speed)
    }

    init(frame: CGRect, origin: CGPoint) {
        self.origin = origin
        super.init(frame: frame)
        isUserInteractionEnabled = false

        transformContainer.frame = bounds
        layer.addSublayer(transformContainer)
        if let backdrop {
            backdrop.frame = bounds
            // Full resolution: a backdrop can sample at a fraction, which would soften the whole screen.
            backdrop.setValue(1.0, forKey: "scale")
            transformContainer.addSublayer(backdrop)
        }
        // The filter reads its map from this sublayer by name.
        displacementMap.name = "displacementMapLayer"
        displacementMap.zPosition = -1
        displacementMap.magnificationFilter = .trilinear
        displacementMap.frame = bounds
        transformContainer.addSublayer(displacementMap)
        if let filter = CALayer.displacementMap() {
            filter.setValue("displacementMapLayer", forKey: "inputSourceSublayerName")
            filter.setValue(-Self.displacementAmount as NSNumber, forKey: "inputAmount")
            filter.setValue(NSValue(cgPoint: CGPoint(x: 0.5, y: 0.5)), forKey: "inputOffset")
            transformContainer.filters = [filter]
        }

        cornerOverlay.zPosition = 1
        transformContainer.addSublayer(cornerOverlay)

        gradient.type = .radial
        gradient.colors = [UIColor(white: 1, alpha: 0), UIColor(white: 1, alpha: 0), UIColor(white: 1, alpha: 0.2), UIColor(white: 1, alpha: 0)].map(\.cgColor)
        gradient.frame = bounds
        gradient.opacity = 0
        layer.addSublayer(gradient)

        prepareMap()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard let window else { return }
        cornerOverlay.contentsScale = window.screen.scale
        cornerOverlay.frame = bounds.insetBy(dx: -Self.cornerOverlayInset, dy: -Self.cornerOverlayInset)
        // A small 9-slice image stretched over the frame, as Telegram's resizable one: rendering it at the
        // screen's size took 20 ms on the main thread, a dropped frame right at the checkmark.
        let overlay = Self.cornerOverlay(radius: displayCornerRadius, scale: window.screen.scale)
        cornerOverlay.contents = overlay.image
        cornerOverlay.contentsCenter = overlay.center
    }

    func start() {
        startTime = CACurrentMediaTime()
        let lifetime = self.lifetime
        if let onReach {
            let delay = Double(onReach.distance) / Double(Ripple.speed)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, let onReach = self.onReach else { return }
                    self.onReach = nil
                    onReach.action()
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + lifetime) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let onReach = self.onReach {
                    self.onReach = nil
                    onReach.action()
                }
                self.removeFromSuperview()
                self.completion?()
            }
        }

        // Every value is set by the animations below: nothing may animate implicitly.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let map = self.map
        displacementMap.contents = Self.makeDisplacementMap(map, time: 0)
        animateGradient(lifetime: lifetime)
        CATransaction.commit()

        // Crossfaded, so every frame gets the map of its own time: the encoding is affine (0.5 + 0.5 · offset), so a
        // blend of two neighbouring maps is the offset in between. Stepped maps aliased against the frames — on
        // the simulator, whose render server draws one or two frames per refresh 3–18 ms apart, a recording with
        // the time slowed 4× met 240 maps a second as 60 a second of host time, and each video frame moved the
        // wave 3, 4 or 5 maps on, a visible stutter (one map per refresh, before, stalled and jumped the same way).
        // 240 a second keeps a step near a map pixel (the front moves ~6 pt). The maps are small (≤ 128 px):
        // ~200 of them, a few MB.
        let framesPerSecond = 240.0
        let count = Int((lifetime * framesPerSecond).rounded(.up)) + 1
        Task.detached(priority: .userInitiated) { [weak self] in
            let images = (0 ..< count).compactMap { index in
                Self.makeDisplacementMap(map, time: Float(Double(index) / framesPerSecond))
            }
            let frames = Frames(images: images)
            await self?.animateDisplacementMap(frames, framesPerSecond: framesPerSecond)
        }
    }

    /// Ready a few milliseconds after the start: the animation begins at the start, so it picks up where the wave is.
    private func animateDisplacementMap(_ frames: Frames, framesPerSecond: Double) {
        guard frames.images.count > 1 else { return }
        let animation = CAKeyframeAnimation(keyPath: "contents")
        animation.values = frames.images
        animation.calculationMode = .linear
        animation.duration = Double(frames.images.count - 1) / framesPerSecond
        animation.beginTime = displacementMap.convertTime(startTime, from: nil)
        animation.fillMode = .both
        animation.isRemovedOnCompletion = false
        animation.preferredFrameRateRange = Self.frameRateRange
        displacementMap.add(animation, forKey: "ripple")
    }

    /// Telegram's grid: one cell per 48pt, the map at half of it, fitted into 128 × 128, width a multiple of 8.
    private func prepareMap() {
        let grid = CGSize(width: max(2, Int(bounds.width / 48) / 2), height: max(2, Int(bounds.height / 48) / 2))
        let fitted = grid.aspectFitted(CGSize(width: 128, height: 128))
        let width = (max(2, Int(fitted.width)) + 7) / 8 * 8
        let height = max(2, Int(fitted.height))
        let count = width * height
        var arrival = [Float](repeating: 0, count: count)
        var pushX = [Float](repeating: 0, count: count)
        var pushY = [Float](repeating: 0, count: count)

        let scaleX = Float(bounds.width) / Float(width)
        let scaleY = Float(bounds.height) / Float(height)
        for py in 0 ..< height {
            let dy = (Float(py) + 0.5) * scaleY - Float(origin.y)
            for px in 0 ..< width {
                let dx = (Float(px) + 0.5) * scaleX - Float(origin.x)
                let distance = (dx * dx + dy * dy).squareRoot()
                let index = py * width + px
                arrival[index] = distance / Ripple.speed
                guard distance >= 1 else { continue }
                var damping: Float = 1
                if distance < Ripple.nearRadius {
                    let t = distance / Ripple.nearRadius
                    damping = Ripple.minScale + (1 - Ripple.minScale) * t * t * (3 - 2 * t)
                }
                // Telegram's offset is the direction away from the origin times -amount.
                pushX[index] = -dx / distance * damping / Self.displacementAmount
                pushY[index] = -dy / distance * damping / Self.displacementAmount
            }
        }
        map = Map(width: width, height: height, arrival: arrival, pushX: pushX, pushY: pushY)
    }

    /// Telegram's `rippleOffset` per map pixel, encoded as their filter wants it: R and G are x and y over
    /// ±`displacementAmount` points around 0.5. Pixels the wave hasn't reached stay neutral.
    private nonisolated static func makeDisplacementMap(_ map: Map, time: Float) -> CGImage? {
        // BGRA in memory (premultipliedFirst, little endian): B = 0xFF, G, R, A = 0xFF.
        let opaqueBlue: UInt32 = 0xFF00_00FF
        func encode(_ value: Float) -> UInt32 {
            UInt32(((0.5 + min(1, max(-1, value)) * 0.5) * 255).rounded())
        }
        let neutral = opaqueBlue | (encode(0) << 16) | (encode(0) << 8)
        var pixels = [UInt32](repeating: neutral, count: map.width * map.height)
        for index in 0 ..< pixels.count {
            let localTime = time - map.arrival[index]
            guard localTime > 0 else { continue }
            let amount = Ripple.amplitude * sin(Ripple.frequency * localTime) * exp(-Ripple.decay * localTime)
            pixels[index] = opaqueBlue | (encode(map.pushX[index] * amount) << 16) | (encode(map.pushY[index] * amount) << 8)
        }
        return pixels.withUnsafeMutableBytes { buffer in
            CGContext(
                data: buffer.baseAddress, width: map.width, height: map.height, bitsPerComponent: 8, bytesPerRow: map.width * 4,
                space: mapColorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            )?.makeImage()
        }
    }

    /// Telegram's wavefront light: a radial gradient whose white ring rides the front, narrowing as it goes. Sampled
    /// at 60 Hz into keyframes, linear between them.
    private func animateGradient(lifetime: CFTimeInterval) {
        let size = bounds.size
        gradient.startPoint = CGPoint(x: origin.x / size.width, y: origin.y / size.height)
        let count = Int((lifetime * 60).rounded(.up)) + 1
        var endPoints: [NSValue] = []
        var locations: [[NSNumber]] = []
        var opacities: [NSNumber] = []
        for index in 0 ..< count {
            let time = CGFloat(index) / 60
            let progress = max(0, time * CGFloat(Ripple.speed) / min(size.width, size.height))
            endPoints.append(NSValue(cgPoint: CGPoint(x: gradient.startPoint.x + progress, y: gradient.startPoint.y + size.width / size.height * progress)))
            let clamped = min(1, progress)
            let wavefront = max(0.01, min(0.99, (1 - clamped) + 0.4 * clamped))
            locations.append([0, 1 - wavefront, 1 - wavefront * 0.5, 1].map { $0 as NSNumber })
            opacities.append(Float(min(1, clamped / 0.15)) as NSNumber)
        }
        gradient.endPoint = endPoints[0].cgPointValue
        gradient.locations = locations[0]
        let beginTime = gradient.convertTime(startTime, from: nil)
        for (keyPath, values) in [("endPoint", endPoints as [Any]), ("locations", locations), ("opacity", opacities)] {
            let animation = CAKeyframeAnimation(keyPath: keyPath)
            animation.values = values
            animation.duration = Double(count - 1) / 60
            animation.beginTime = beginTime
            animation.fillMode = .both
            animation.isRemovedOnCompletion = false
            animation.preferredFrameRateRange = Self.frameRateRange
            gradient.add(animation, forKey: "ripple-\(keyPath)")
        }
    }

    @MainActor private static var cachedCornerOverlay: (radius: CGFloat, scale: CGFloat, image: CGImage?, center: CGRect)?

    /// Black outside a rounded rect of the display's radius, `cornerOverlayInset` in from the edges, as the
    /// corners of a (2 · extent + 1)² image whose middle pixel row and column stretch.
    static func cornerOverlay(radius: CGFloat, scale: CGFloat) -> (image: CGImage?, center: CGRect) {
        if let cached = cachedCornerOverlay, cached.radius == radius, cached.scale == scale {
            return (cached.image, cached.center)
        }
        let extent = ceil(radius + cornerOverlayInset)
        let side = extent * 2 + 1
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            let bounds = CGRect(x: 0, y: 0, width: side, height: side)
            UIColor.black.setFill()
            context.fill(bounds)
            context.cgContext.setBlendMode(.clear)
            UIBezierPath(roundedRect: bounds.insetBy(dx: cornerOverlayInset, dy: cornerOverlayInset), cornerRadius: radius).fill()
        }.cgImage
        let center = CGRect(x: extent / side, y: extent / side, width: 1 / side, height: 1 / side)
        cachedCornerOverlay = (radius, scale, image, center)
        return (image, center)
    }
}
