import SwiftUI
import MetalKit
#if os(iOS)
import CoreHaptics
#endif

// MARK: - Configuration

public struct DiamondStyle: Equatable {
    /// Material palette, independent of the scene background and animation mode.
    public enum Appearance: UInt32, CaseIterable, Sendable {
        case blue = 0
        case white = 1
        case cool = 2

        var title: String {
            switch self {
            case .blue: return "Blue"
            case .white: return "White"
            case .cool: return "Cool"
            }
        }
    }
    public var appearance: Appearance = .blue
    public enum AnimationMode: String, CaseIterable, Sendable {
        case continuous
        case reference
        /// Fast initial spin, smoothly settling into continuous rotation.
        case entrance
    }
    public var animationMode: AnimationMode = .entrance
    /// Radians per second. The default matches Telegram: one full turn in about 10.54 seconds.
    /// Steady speed for continuous/entrance rotation; reference motion uses a 3-second cycle.
    public var rotationSpeed: Float = 2 * .pi / 18 * 1.70775
    public var isRotating: Bool = true
    public var sparkles: Bool = true
    /// Trigger the main sparkle from accumulated rotation instead of the timed loop.
    public var mainSparkleOnRotation: Bool = false
    /// Decorative stars behind the stone, separate from its surface sparkles.
    public var backgroundStars: Bool = true
    /// Camera-dependent narrowing during rotation, enabled in the Telegram version.
    public var widthCompensation: Bool = true
    public var refraction: Float = 0.72
    public var brightness: Float = 1
    public var zoom: Float = 0.72
    public var whiten: Float = 0
    public var swayScale: Float = 0
    public var tilt: Float = 0
    public var releaseDecay: Float = 0
    public var releaseTilt: Float = 0
    public var dragGrow: Float = 1
    public var growShift: Float = 0
    /// Like `growShift`, sideways: points per unit of growth the stone moves right while grown (negative,
    /// left). With both at half the stone's size it grows from its top left corner instead of its center.
    public var growShiftX: Float = 0
    public var growDamping: Float = 0.42
    /// Fixed diamond width in points; zero uses zoom and the view size.
    public var widthPoints: Float = 0
    public var starOpacity: Float = 1
    public var starZoom: Float = 1
    public var starEmission: Float = 1
    public var burstSize: Float = 1
    public var steadyStars: Bool = true
    /// How touches drive the stone.
    public enum Interaction: Sendable {
        /// Drag to rotate and tilt, tap either side to nudge, pinch to zoom.
        case standard
        /// Touching grows the stone to `dragGrow`; while held, dragging rotates and tilts it, and on
        /// release it keeps spinning with the swipe's velocity, slowing down over `releaseDecay` seconds.
        case pressToGrow
    }
    public var interaction: Interaction = .standard
    /// Diameter of the touchable area around the view's center, in points; zero uses the whole view.
    public var hitDiameter: Float = 0
    /// Upper bound of the release spin for `.pressToGrow`, in radians per second; also the top
    /// speed that repeated taps build up to.
    public var maxReleaseSpin: Float = 25
    /// Spin each quick tap adds in `.pressToGrow`, in radians per second.
    public var tapSpinStep: Float = 7
    /// How many quick taps in a row (less than a second apart) reach top speed at the latest.
    public var tapsToTopSpin: Int = 4
    /// How long the spin keeps going once taps reach top speed (decay time constant, seconds).
    public var topSpinCoast: Float = 2.5
    /// Brightness of background stars (1 = default; above 1 they glow brighter, beyond SDR white with HDR).
    public var starBrightness: Float = 1
    /// Whether the entrance animation starts with a burst of background stars.
    public var entranceStars: Bool = true
    /// Extra rotation around the vertical axis, in radians, e.g. from device tilt. Changes shift the
    /// stone's rotation (and its facet highlights) without affecting its spin.
    public var yawOffset: Float = 0
    /// Peak of the idle up-and-down float, in points; it fades out while the stone is held. Zero disables it.
    public var floatAmplitude: Float = 0
    /// Duration of one float cycle, in seconds.
    public var floatPeriod: Float = 3
    public init() {}
}

/// A red-channel mask refracted through the stone. The rect is in points,
/// relative to the scene's center; uv selects its region in the texture.
public struct DiamondRefractionSource: Equatable {
    public enum Mode: Sendable {
        /// The red channel is an alpha mask drawn in a single tint (e.g. a glyph).
        case mask
        /// The texture is what lies behind the stone, in color with premultiplied alpha: the stone shows
        /// it bent by its facets and tinted by the stone's color, mixed in by the refraction strength.
        /// Load it without sRGB decoding.
        case color
    }

    public let texture: MTLTexture
    public let uv: SIMD4<Float>
    public let rect: CGRect
    public let mode: Mode
    /// `.color` only: the color the texture's content sits on (sRGB-encoded, 0...1). The stone takes
    /// its hue with a luminosity blend, keeping its own shading, so it matches its surroundings.
    public let backgroundColor: SIMD3<Float>?

    public init(texture: MTLTexture, uv: SIMD4<Float>, rect: CGRect, mode: Mode = .mask,
                backgroundColor: SIMD3<Float>? = nil) {
        self.texture = texture
        self.uv = uv
        self.rect = rect
        self.mode = mode
        self.backgroundColor = backgroundColor
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.texture === rhs.texture && lhs.uv == rhs.uv && lhs.rect == rhs.rect && lhs.mode == rhs.mode
            && lhs.backgroundColor == rhs.backgroundColor
    }

    /// Uploads `image` (e.g. from `ImageRenderer`) as the whole texture, as sRGB-encoded RGBA8 without
    /// sRGB decoding, matching how the stone is shaded. Returns nil without a Metal device.
    public init?(image: CGImage, rect: CGRect, mode: Mode = .color, backgroundColor: SIMD3<Float>? = nil) {
        let width = image.width, height = image.height, bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(
                    data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: bytesPerRow, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = .shaderRead
        guard drawn, let device = MTLCreateSystemDefaultDevice(),
              let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                        withBytes: pixels, bytesPerRow: bytesPerRow)
        self.init(texture: texture, uv: SIMD4(0, 0, 1, 1), rect: rect, mode: mode, backgroundColor: backgroundColor)
    }
}

/// Core Animation blend mode for the diamond's layer, blending the rendered stone with whatever
/// is behind the view. (SwiftUI's `blendMode` doesn't reach content outside the Metal layer.)
public enum DiamondCompositingFilter: String, CaseIterable, Sendable {
    case screen = "screenBlendMode"
    case overlay = "overlayBlendMode"
    case softLight = "softLightBlendMode"
    case hardLight = "hardLightBlendMode"
    case colorDodge = "colorDodgeBlendMode"
    case luminosity = "luminosityBlendMode"
    case plusLighter = "plusL"
}

// MARK: - SwiftUI view

/// A transparent, self-contained Metal gemstone. Drag horizontally to spin, vertically
/// to tilt, pinch to zoom, or tap either side to push and then accelerate the spin.
public struct GramDiamondView: View {
    public var style: DiamondStyle
    public var resetID: Int
    public var refractionSource: DiamondRefractionSource?
    public var refractionStrength: Float = 0
    public var interactionScale: Float = 1
    public var compositingFilter: DiamondCompositingFilter?
    /// Renders into an extended-dynamic-range target and lifts the stone's highlights above SDR white
    /// on HDR screens. It sets up the Metal view, so it's read when the view is created: to switch it,
    /// give the view a new identity (e.g. `.id(highDynamicRange)`).
    public var highDynamicRange = false
    /// With `highDynamicRange`, how far the brightest highlights go above SDR white (0.4 = 40% brighter).
    /// Changes apply smoothly, without recreating the view.
    public var highlightBoost: Float = 0.4
    /// With `highDynamicRange`, applies the boost only while the stone is grown (held), easing it in
    /// and out with the growth.
    public var highlightBoostWhileGrownOnly = false
    /// If set, the renderer writes the stone's current rotation and growth into it every frame, e.g.
    /// to move things around the stone in step with it.
    public var pose: DiamondPose?
    /// `.pressToGrow`: called with true when the stone is grabbed and false when it's let go, e.g. to
    /// stop an enclosing scroll view from taking over the gesture.
    public var onPressChanged: ((Bool) -> Void)?
    /// Called on the main thread after each frame is presented, with the animation time; e.g. to learn
    /// when a new view has drawn its first frame. (Also drives the demo's reference comparison.)
    public var frameObserver: ((Float) -> Void)?
    /// Holds the stone on its current frame (e.g. while it's covered; also the demo's
    /// synchronized reference comparison).
    public var playbackPaused = false
    /// Each change spins the stone as a tap on it would (adding `tapSpinStep`, building to top
    /// speed with a star burst): for taps on something the stone stands in for.
    public var spinTrigger = 0
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @StateObject private var controller = DiamondViewController()
    @State private var lastTranslation: CGSize = .zero
    @State private var initialZoom: Float?
    @State private var isVisible = true
    /// True while a `.pressToGrow` touch is down. Unlike `onEnded`, it also resets when the system
    /// cancels the gesture (e.g. a scroll view takes over a fast swipe), so the stone is always released.
    @GestureState private var isPressing = false
    @State private var pressStart: CFTimeInterval = 0
    @State private var pressVelocityX: CGFloat = 0
    @State private var pressScale: Float = 100

    /// On iOS `.pressToGrow` touches are tracked by `DiamondPressRecognizer` on the Metal view.
    #if os(iOS)
    private static let tracksPressInUIKit = true
    #else
    private static let tracksPressInUIKit = false
    #endif

    public init(style: DiamondStyle = .init(), resetID: Int = 0) {
        self.style = style
        self.resetID = resetID
    }

    public var body: some View {
        GeometryReader { geometry in
            ZStack {
                let _ = { controller.pose = pose }()
                DiamondSurface(controller: controller, style: style,
                               active: scenePhase == .active && isVisible, reduceMotion: reduceMotion,
                               lightBackground: colorScheme == .light, playbackPaused: playbackPaused,
                               frameObserver: frameObserver, refractionSource: refractionSource,
                               refractionStrength: refractionStrength, interactionScale: interactionScale,
                               compositingFilter: compositingFilter, onPressChanged: onPressChanged,
                               highDynamicRange: highDynamicRange,
                               highlightBoost: highDynamicRange ? highlightBoost : 0,
                               highlightBoostWhileGrownOnly: highlightBoostWhileGrownOnly)
                if let error = controller.error {
                    ContentUnavailableView("Metal", systemImage: "diamond", description: Text(error))
                }
            }
            .contentShape(CenteredCircle(diameter: CGFloat(style.hitDiameter)))
            .gesture(standardGesture(in: geometry.size),
                     including: style.interaction == .standard ? .all : .subviews)
            .gesture(pressGesture(in: geometry.size),
                     including: style.interaction == .pressToGrow && !Self.tracksPressInUIKit ? .all : .subviews)
            .simultaneousGesture(magnificationGesture,
                                 including: style.interaction == .standard ? .all : .subviews)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(style.appearance.title) 3D diamond")
            .accessibilityHint(style.interaction == .pressToGrow
                ? "Touch and hold to enlarge the diamond, drag to rotate and tilt it, swipe or tap repeatedly to spin it."
                : "Drag to rotate. Tap either side to nudge the diamond; tap again to spin it with a burst of stars.")
            .accessibilityAdjustableAction { direction in
                controller.renderer?.motion.nudgeYaw(by: direction == .increment ? .pi / 8 : -.pi / 8)
                controller.redrawIfPaused()
            }
            .accessibilityAction(named: Text("Reset view")) { reset() }
        }
        .onChange(of: resetID) { _, _ in reset() }
        .onChange(of: spinTrigger) { _, _ in
            _ = controller.renderer?.externalTapSpin(at: CACurrentMediaTime())
            controller.redrawIfPaused()
        }
        .onChange(of: isPressing) { _, pressing in
            guard !pressing, let renderer = controller.renderer, renderer.motion.isDragging else { return }
            // Cancelled without `onEnded`: let go with the finger's last velocity.
            renderer.updateMotion(at: CACurrentMediaTime())
            renderer.release(velocityX: pressVelocityX, scale: pressScale, at: CACurrentMediaTime())
            lastTranslation = .zero
            onPressChanged?(false)
            controller.redrawIfPaused()
        }
        .onAppear { isVisible = true }
        .onDisappear {
            isVisible = false
            controller.view?.isPaused = true
            controller.renderer?.resetClock()
            cancelInteraction()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { cancelInteraction() }
        }
    }

    /// Drops any drag or pinch in progress without a release spin (view gone, app inactive).
    private func cancelInteraction() {
        if controller.renderer?.motion.isDragging == true {
            controller.renderer?.motion.end(at: CACurrentMediaTime(), cancelled: true)
            onPressChanged?(false)
        }
        lastTranslation = .zero
        initialZoom = nil
    }

    private func standardGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 5)
            .onChanged { value in
                guard scenePhase == .active, isVisible, let renderer = controller.renderer else { return }
                let now = CACurrentMediaTime()
                renderer.updateMotion(at: now)
                if !renderer.motion.isDragging { renderer.motion.begin(at: now) }
                renderer.motion.drag(dx: Float(value.translation.width - lastTranslation.width),
                                     dy: Float(value.translation.height - lastTranslation.height),
                                     scale: Float(min(size.width, size.height)), at: now)
                lastTranslation = value.translation
                controller.redrawIfPaused()
            }
            .onEnded { value in
                guard scenePhase == .active, isVisible, let renderer = controller.renderer else { return }
                let now = CACurrentMediaTime()
                renderer.updateMotion(at: now)
                if value.translation != lastTranslation {
                    renderer.motion.drag(dx: Float(value.translation.width - lastTranslation.width),
                                         dy: Float(value.translation.height - lastTranslation.height),
                                         scale: Float(min(size.width, size.height)), at: now)
                }
                if renderer.endDrag(velocityX: value.velocity.width, at: now) {
                    controller.feedback(burst: true)
                }
                lastTranslation = .zero
                controller.redrawIfPaused()
            }
            .exclusively(before: SpatialTapGesture().onEnded { value in
                guard scenePhase == .active, isVisible,
                      let burst = controller.renderer?.tap(
                        horizontalOffset: value.location.x - size.width / 2,
                        at: CACurrentMediaTime()) else { return }
                controller.feedback(burst: burst)
            })
    }

    /// `.pressToGrow`: the stone is grabbed on touch-down (and grows), follows the finger while held,
    /// and spins on with the swipe's velocity once released.
    private func pressGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($isPressing) { _, isPressing, _ in isPressing = true }
            .onChanged { value in
                guard scenePhase == .active, isVisible, let renderer = controller.renderer else { return }
                let now = CACurrentMediaTime()
                renderer.updateMotion(at: now)
                if !renderer.motion.isDragging {
                    renderer.motion.begin(at: now)
                    lastTranslation = .zero
                    pressStart = now
                    pressScale = Float(min(size.width, size.height))
                    onPressChanged?(true)
                }
                pressVelocityX = value.velocity.width
                renderer.motion.drag(dx: Float(value.translation.width - lastTranslation.width),
                                     dy: Float(value.translation.height - lastTranslation.height),
                                     scale: Float(min(size.width, size.height)), at: now)
                lastTranslation = value.translation
                controller.redrawIfPaused()
            }
            .onEnded { value in
                guard let renderer = controller.renderer else { return }
                let now = CACurrentMediaTime()
                renderer.updateMotion(at: now)
                if value.translation != lastTranslation {
                    renderer.motion.drag(dx: Float(value.translation.width - lastTranslation.width),
                                         dy: Float(value.translation.height - lastTranslation.height),
                                         scale: Float(min(size.width, size.height)), at: now)
                }
                let burst = renderer.endPress(duration: now - pressStart, translation: value.translation,
                                              locationX: value.location.x, width: size.width,
                                              velocityX: value.velocity.width,
                                              scale: Float(min(size.width, size.height)), at: now)
                if burst { controller.feedback(burst: true) }
                lastTranslation = .zero
                onPressChanged?(false)
                controller.redrawIfPaused()
            }
    }

    private var magnificationGesture: some Gesture {
        MagnificationGesture()
            .onChanged { value in
                guard let renderer = controller.renderer else { return }
                if initialZoom == nil { initialZoom = renderer.motion.zoom }
                renderer.motion.zoom = min(1.6, max(0.6, (initialZoom ?? 1) * Float(value)))
                controller.redrawIfPaused()
            }
            .onEnded { _ in initialZoom = nil }
    }

    private func reset() {
        controller.renderer?.resetAnimation()
        lastTranslation = .zero
        initialZoom = nil
        controller.redrawIfPaused()
    }
}

/// Circular hit area centered in the view; a zero diameter covers the whole view.
private struct CenteredCircle: Shape {
    var diameter: CGFloat

    func path(in rect: CGRect) -> Path {
        guard diameter > 0 else { return Path(rect) }
        return Path(ellipseIn: CGRect(x: rect.midX - diameter / 2, y: rect.midY - diameter / 2,
                                      width: diameter, height: diameter))
    }
}

// MARK: - Metal view integration

final class DiamondViewController: NSObject, ObservableObject {
    @Published var error: String?
    var renderer: DiamondRenderer?
    weak var view: MTKView?
    var onPressChanged: ((Bool) -> Void)?
    var pose: DiamondPose?

    #if os(iOS)
    private(set) lazy var pressRecognizer = DiamondPressRecognizer(target: self, action: #selector(handlePress(_:)))
    private var pressStart: CFTimeInterval = 0
    private var pressTranslation: CGSize = .zero

    /// `.pressToGrow`: grab on touch-down (the stone grows), rotate and tilt while held, then either
    /// speed the spin up (a quick tap) or let it spin on with the swipe's velocity.
    @objc private func handlePress(_ recognizer: DiamondPressRecognizer) {
        guard let renderer, let view = recognizer.view else { return }
        let now = CACurrentMediaTime()
        let size = view.bounds.size
        let scale = Float(min(size.width, size.height))
        renderer.updateMotion(at: now)
        switch recognizer.state {
        case .began:
            renderer.motion.begin(at: now)
            pressStart = now
            pressTranslation = .zero
            onPressChanged?(true)
        case .changed, .ended:
            let translation = recognizer.translation
            renderer.motion.drag(dx: Float(translation.width - pressTranslation.width),
                                 dy: Float(translation.height - pressTranslation.height),
                                 scale: scale, at: now)
            pressTranslation = translation
            guard recognizer.state == .ended else { break }
            let burst = renderer.endPress(duration: now - pressStart, translation: translation,
                                          locationX: recognizer.location.x, width: size.width,
                                          velocityX: recognizer.velocityX, scale: scale, at: now)
            if burst { feedback(burst: true) }
            onPressChanged?(false)
        case .cancelled, .failed:
            if renderer.motion.isDragging {
                renderer.release(velocityX: recognizer.velocityX, scale: scale, at: now)
            }
            // Always unlock: the press may already have been ended (app inactive, view gone).
            onPressChanged?(false)
        default:
            break
        }
        redrawIfPaused()
    }
    #endif

    func makeView(highDynamicRange: Bool = false) -> MTKView {
        let view = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        self.view = view
        // HDR: half-float target in extended sRGB, so values above 1 show brighter than SDR white.
        view.colorPixelFormat = highDynamicRange ? .rgba16Float : .bgra8Unorm
        #if os(iOS)
        if highDynamicRange, let layer = view.layer as? CAMetalLayer {
            layer.wantsExtendedDynamicRangeContent = true
            layer.colorspace = CGColorSpace(name: CGColorSpace.extendedSRGB)
        }
        #endif
        view.depthStencilPixelFormat = .depth32Float
        view.clearColor = MTLClearColorMake(0, 0, 0, 0)
        view.sampleCount = view.device?.supportsTextureSampleCount(4) == true ? 4 : 1
        view.preferredFramesPerSecond = 60
        view.framebufferOnly = true
        #if os(iOS)
        view.isOpaque = false
        view.backgroundColor = .clear
        #else
        view.wantsLayer = true
        view.layer?.isOpaque = false
        #endif
        do {
            guard let device = view.device else { throw DiamondRenderer.Failure.unavailable }
            let renderer = try DiamondRenderer(device: device, sampleCount: view.sampleCount,
                                               colorPixelFormat: view.colorPixelFormat)
            self.renderer = renderer
            view.delegate = renderer
        } catch {
            view.isPaused = true
            DispatchQueue.main.async { [weak self] in self?.error = error.localizedDescription }
        }
        return view
    }

    func update(style: DiamondStyle, active: Bool, reduceMotion: Bool, lightBackground: Bool,
                playbackPaused: Bool, frameObserver: ((Float) -> Void)?,
                refractionSource: DiamondRefractionSource?, refractionStrength: Float, interactionScale: Float) {
        renderer?.style = style
        renderer?.pose = pose
        renderer?.reduceMotion = reduceMotion
        renderer?.lightBackground = lightBackground
        renderer?.frameObserver = frameObserver
        renderer?.refractionSource = refractionSource
        renderer?.refractionStrength = refractionStrength
        renderer?.interactionScale = interactionScale
        let paused = !active || reduceMotion || playbackPaused || renderer == nil
        if view?.isPaused != paused { renderer?.resetClock() }
        view?.isPaused = paused
        if active { redrawIfPaused() }
    }

    func redrawIfPaused() {
        if view?.isPaused == true {
            renderer?.resetClock()
            view?.draw()
        }
    }

    /// Haptics only accompany star bursts: a sparkling crackle of quick taps that fades out.
    func feedback(burst: Bool) {
        #if os(iOS)
        guard burst else { return }
        if !playSparkleHaptics() {
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        }
        #endif
    }

    #if os(iOS)
    private var hapticEngine: CHHapticEngine?

    private func playSparkleHaptics() -> Bool {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return false }
        do {
            if hapticEngine == nil {
                let engine = try CHHapticEngine()
                engine.playsHapticsOnly = true
                engine.isAutoShutdownEnabled = true
                engine.resetHandler = { [weak engine] in try? engine?.start() }
                hapticEngine = engine
            }
            guard let engine = hapticEngine, let pattern = Self.sparklePattern else { return false }
            try engine.start()
            try engine.makePlayer(with: pattern).start(atTime: CHHapticTimeImmediate)
            return true
        } catch {
            return false
        }
    }

    /// A strong thump with a short swell, then ~18 crackling taps that speed up and fade over ~1 s.
    private static let sparklePattern: CHHapticPattern? = {
        var events = [
            CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 1),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.7),
            ], relativeTime: 0),
            CHHapticEvent(eventType: .hapticContinuous, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.5),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.2),
            ], relativeTime: 0, duration: 0.18),
        ]
        var time = 0.08
        for index in 0..<18 {
            let progress = Float(index) / 17
            events.append(CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.85 - 0.6 * progress),
                // Alternate crisp and softer ticks, like sparks.
                CHHapticEventParameter(parameterID: .hapticSharpness, value: index % 3 == 0 ? 0.95 : 0.55),
            ], relativeTime: time))
            time += 0.035 + 0.03 * Double(progress)
        }
        return try? CHHapticPattern(events: events, parameters: [])
    }()
    #endif
}

#if os(iOS)
private struct DiamondSurface: UIViewRepresentable {
    let controller: DiamondViewController
    var style: DiamondStyle
    var active: Bool
    var reduceMotion: Bool
    var lightBackground: Bool
    var playbackPaused: Bool
    var frameObserver: ((Float) -> Void)?
    var refractionSource: DiamondRefractionSource?
    var refractionStrength: Float
    var interactionScale: Float
    var compositingFilter: DiamondCompositingFilter?
    var onPressChanged: ((Bool) -> Void)?
    var highDynamicRange: Bool
    var highlightBoost: Float
    var highlightBoostWhileGrownOnly: Bool
    func makeUIView(context: Context) -> MTKView {
        let view = controller.makeView(highDynamicRange: highDynamicRange)
        view.addGestureRecognizer(controller.pressRecognizer)
        return view
    }
    func updateUIView(_ view: MTKView, context: Context) {
        view.layer.compositingFilter = compositingFilter?.rawValue
        controller.pressRecognizer.isEnabled = style.interaction == .pressToGrow && active
        controller.pressRecognizer.hitDiameter = CGFloat(style.hitDiameter)
        controller.onPressChanged = onPressChanged
        controller.renderer?.highlightBoost = highlightBoost
        controller.renderer?.highlightBoostWhileGrownOnly = highlightBoostWhileGrownOnly
        controller.update(style: style, active: active, reduceMotion: reduceMotion, lightBackground: lightBackground,
                          playbackPaused: playbackPaused, frameObserver: frameObserver,
                          refractionSource: refractionSource, refractionStrength: refractionStrength,
                          interactionScale: interactionScale)
    }
    static func dismantleUIView(_ view: MTKView, coordinator: ()) { view.isPaused = true; view.delegate = nil }
}
#else
private struct DiamondSurface: NSViewRepresentable {
    let controller: DiamondViewController
    var style: DiamondStyle
    var active: Bool
    var reduceMotion: Bool
    var lightBackground: Bool
    var playbackPaused: Bool
    var frameObserver: ((Float) -> Void)?
    var refractionSource: DiamondRefractionSource?
    var refractionStrength: Float
    var interactionScale: Float
    var compositingFilter: DiamondCompositingFilter?
    var onPressChanged: ((Bool) -> Void)?
    var highDynamicRange: Bool
    var highlightBoost: Float
    var highlightBoostWhileGrownOnly: Bool
    func makeNSView(context: Context) -> MTKView { controller.makeView(highDynamicRange: highDynamicRange) }
    func updateNSView(_ view: MTKView, context: Context) {
        view.layer?.compositingFilter = compositingFilter?.rawValue
        controller.renderer?.highlightBoost = highlightBoost
        controller.renderer?.highlightBoostWhileGrownOnly = highlightBoostWhileGrownOnly
        controller.update(style: style, active: active, reduceMotion: reduceMotion, lightBackground: lightBackground,
                          playbackPaused: playbackPaused, frameObserver: frameObserver,
                          refractionSource: refractionSource, refractionStrength: refractionStrength,
                          interactionScale: interactionScale)
    }
    static func dismantleNSView(_ view: MTKView, coordinator: ()) { view.isPaused = true; view.delegate = nil }
}
#endif

/// The stone's current rotation and growth, written by the renderer every frame. Not observable:
/// read it from something that redraws on its own clock (e.g. a `TimelineView`).
public final class DiamondPose {
    /// Rotation around the vertical axis, in radians (wraps every full turn).
    public internal(set) var yaw: Float = 0
    public internal(set) var pitch: Float = 0
    /// How far the stone has grown toward `dragGrow` while held, 0...1.
    public internal(set) var heldProgress: Float = 0
    public init() {}
}
