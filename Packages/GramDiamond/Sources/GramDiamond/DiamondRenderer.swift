import MetalKit
import simd

final class DiamondRenderer: NSObject, MTKViewDelegate {
    struct StarUniforms {
        var projection: simd_float4x4
        var animation: SIMD4<Float>
        var layout: SIMD4<Float>
        var appearance: SIMD4<Float>
        var tint: SIMD4<Float>
    }
    struct Uniforms {
        var model: simd_float4x4
        var projection: simd_float4x4
        var inverseModel: simd_float4x4
        var parameters: SIMD4<Float>
        var viewport: SIMD4<Float>
        var sparkleShape: SIMD4<Float>
        var sparkleHalo: SIMD4<Float>
        var crownGradient: SIMD4<Float>
        var pavilionGradient: SIMD4<Float>
        var lightSweep: SIMD4<Float>
        var facetProjection: SIMD4<Float>
        var crownSweep: SIMD4<Float>
        var rightCrownSweep: SIMD4<Float>
        var leftCrownSweep: SIMD4<Float>
        var pavilionSweep: SIMD4<Float>
        var rightPavilionSweep: SIMD4<Float>
        var leftPavilionSweep: SIMD4<Float>
        var appearance: SIMD4<Float>
        var referenceCrownFlash: SIMD4<Float>
        var referencePavilionFlash: SIMD4<Float>
    }

    private struct LensUniforms {
        var rect: SIMD4<Float>
        var uv: SIMD4<Float>
        var viewport: SIMD4<Float> // pixel center, pixels per point, edge count
        var parameters: SIMD4<Float> // strength, yaw, radius in points, mode (0 mask, 1 dark mask, 2 color)
        var center: SIMD4<Float> // stone center in points (x, y)
        var tint: SIMD4<Float> // color backdrop's background color (rgb), enabled (w)
    }

    private struct Lens {
        let pipeline: MTLRenderPipelineState
        let texture: MTLTexture
        var uniforms: LensUniforms
        let edges: [SIMD4<Float>]
    }

    enum Failure: LocalizedError {
        case unavailable, resource(String)
        var errorDescription: String? {
            switch self {
            case .unavailable:
                return "Metal unavailable"
            case .resource(let name):
                return "Metal resource failure: \(name)."
            }
        }
    }

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let library: MTLLibrary
    let sampleCount: Int
    let colorPixelFormat: MTLPixelFormat
    /// Extra brightness for the stone's highlights above SDR white; needs a float, EDR-enabled target.
    var highlightBoost: Float = 0
    /// Applies the highlight boost only as the stone grows while held.
    var highlightBoostWhileGrownOnly = false
    /// The boost actually applied, eased toward its target so HDR fades in and out smoothly.
    private var appliedHighlightBoost: Float = 0
    /// Written with the stone's rotation and growth every frame, for things that move with it.
    var pose: DiamondPose?
    private let pipeline: MTLRenderPipelineState
    private let sparklePipeline: MTLRenderPipelineState
    private let referenceHighlightPipeline: MTLRenderPipelineState
    private let depthState: MTLDepthStencilState
    private let sparkleDepthState: MTLDepthStencilState
    private let vertexBuffer: MTLBuffer
    private let planeBuffer: MTLBuffer
    private let mainSparkleBuffer: MTLBuffer
    private let smallSparkleBuffer: MTLBuffer
    private let streakBuffer: MTLBuffer
    private let streakVertexCount: Int
    private let sparkleAnchorBuffer: MTLBuffer
    private let mainSparkleVertexCount: Int
    private let smallSparkleVertexCount: Int
    private let vertexCount: Int
    private let planeCount: Int
    private let geometry: DiamondGeometry
    private let facetProjection: SIMD4<Float>
    private lazy var referenceHighlights = DiamondSparkleGeometry.Reference(geometry: self.geometry)
    private lazy var whiteReferenceHighlights = DiamondSparkleGeometry.Reference(geometry: self.geometry, appearance: .white)
    private let silhouette: DiamondSilhouette
    private let lensVertices: [SIMD4<Float>]

    private lazy var starPipeline: MTLRenderPipelineState? = {
        let library = self.library
        return try? Self.makePipeline(device: self.device, library: library, sampleCount: self.sampleCount,
            colorPixelFormat: self.colorPixelFormat, vertex: "backgroundStarVertex", fragment: "backgroundStarFragment", blending: true)
    }()

    private lazy var glassPipeline: MTLRenderPipelineState? = {
        let library = self.library
        return try? Self.makePipeline(device: self.device, library: library, sampleCount: self.sampleCount,
            colorPixelFormat: self.colorPixelFormat, vertex: "diamondVertex", fragment: "diamondFragment", blending: true)
    }()

    private lazy var lensPipeline: MTLRenderPipelineState? = {
        let library = self.library
        return try? Self.makePipeline(device: self.device, library: library, sampleCount: self.sampleCount,
            colorPixelFormat: self.colorPixelFormat, vertex: "diamondVertex", fragment: "diamondLensFragment", blending: true)
    }()

    var motion = DiamondMotion()
    var style = DiamondStyle() {
        didSet {
            guard style != oldValue else { return }
            updateMotionStyle()
            if style.yawOffset != oldValue.yawOffset { motion.offsetYaw(by: style.yawOffset - oldValue.yawOffset) }
            if !style.backgroundStars { starBursts.removeAll() }
            // Seed 0 is only used by the entrance burst.
            if !style.entranceStars { starBursts.removeAll { $0.seed == 0 } }
            if oldValue.animationMode != style.animationMode { resetAnimation() }
            else if style.animationMode == .reference && oldValue.appearance != style.appearance {
                motion.changeReferenceAppearance(from: oldValue.appearance, to: style.appearance, time: elapsed)
            }
        }
    }
    var reduceMotion = false
    var lightBackground = false
    var frameObserver: ((Float) -> Void)?
    private var lastTime: CFTimeInterval?
    private(set) var elapsed: Float = 0
    private(set) var starBursts = [DiamondStarBurst(startTime: 0, seed: 0)]
    private var nextBurstSeed: UInt32 = 1

    private(set) var grow: Float = 1
    /// Whether the current spin comes from a swipe release (it keeps the stone grown), not from taps.
    private var tapStreak = 0
    private var lastTapTime: CFTimeInterval = 0
    private var growVelocity: Float = 0
    var interactionScale: Float = 1
    var refractionSource: DiamondRefractionSource?
    var refractionStrength: Float = 0
    var pixelsPerPoint: Float = 1

    private func updateMotionStyle() {
        motion.mainSparkleOnRotation = style.mainSparkleOnRotation
        motion.swayScale = style.swayScale
        motion.tilt = style.tilt
        motion.releaseDecay = style.releaseDecay
        motion.releaseTilt = style.releaseTilt
    }

    init(device: MTLDevice, sampleCount: Int = 4, colorPixelFormat: MTLPixelFormat = .bgra8Unorm) throws {
        self.device = device
        self.sampleCount = sampleCount
        self.colorPixelFormat = colorPixelFormat
        guard let queue = device.makeCommandQueue() else { throw Failure.unavailable }
        self.queue = queue
        let cachedData = DiamondRenderData.load()
        let renderData: DiamondRenderData
        if let cachedData {
            renderData = cachedData
        } else {
            renderData = DiamondRenderData()
            renderData.store()
        }
        let geometry = renderData.geometry
        self.geometry = geometry
        self.facetProjection = renderData.facetProjection
        self.silhouette = renderData.silhouette
        self.lensVertices = renderData.lensVertices
        vertexCount = geometry.vertices.count
        planeCount = geometry.planes.count
        guard let vb = geometry.vertices.withUnsafeBytes({ bytes in
            device.makeBuffer(bytes: bytes.baseAddress!, length: bytes.count, options: .storageModeShared)
        }), let pb = geometry.planes.withUnsafeBytes({ bytes in
            device.makeBuffer(bytes: bytes.baseAddress!, length: bytes.count, options: .storageModeShared)
        }) else { throw Failure.resource("geometry") }
        vertexBuffer = vb
        planeBuffer = pb
        vertexBuffer.label = "GramDiamond • bevelled cut"
        planeBuffer.label = "GramDiamond • optical hull"
        let sparkles = renderData.sparkles
        mainSparkleVertexCount = sparkles.main.count
        smallSparkleVertexCount = sparkles.small.count
        streakVertexCount = sparkles.streakVertices.count
        guard let main = sparkles.main.withUnsafeBytes({ bytes in
            device.makeBuffer(bytes: bytes.baseAddress!, length: bytes.count, options: .storageModeShared)
        }), let small = sparkles.small.withUnsafeBytes({ bytes in
            device.makeBuffer(bytes: bytes.baseAddress!, length: bytes.count, options: .storageModeShared)
        }), let streaks = sparkles.streakVertices.withUnsafeBytes({ bytes in
            device.makeBuffer(bytes: bytes.baseAddress!, length: bytes.count, options: .storageModeShared)
        }) else { throw Failure.resource("sparkle contours") }
        mainSparkleBuffer = main
        smallSparkleBuffer = small
        streakBuffer = streaks
        let anchors = renderData.anchors
        guard let anchorBuffer = anchors.withUnsafeBytes({ bytes in
            device.makeBuffer(bytes: bytes.baseAddress!, length: bytes.count, options: .storageModeShared)
        }) else { throw Failure.resource("sparkle anchors") }
        sparkleAnchorBuffer = anchorBuffer

        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle(for: DiamondRenderer.self)
        #endif
        let library: MTLLibrary
        if let compiled = try? device.makeDefaultLibrary(bundle: bundle) {
            library = compiled
        } else if let url = bundle.url(forResource: "Diamond", withExtension: "metal") {
            library = try device.makeLibrary(source: String(contentsOf: url), options: nil)
        } else { throw Failure.resource("Diamond.metal / default.metallib") }

        self.library = library

        func makePipeline(vertex: String, fragment: String, blending: Bool) throws -> MTLRenderPipelineState {
            return try Self.makePipeline(device: device, library: library, sampleCount: sampleCount,
                colorPixelFormat: colorPixelFormat, vertex: vertex, fragment: fragment, blending: blending)
        }
        pipeline = try makePipeline(vertex: "diamondVertex", fragment: "diamondFragment", blending: false)
        sparklePipeline = try makePipeline(vertex: "sparkleVertex", fragment: "sparkleFragment", blending: true)
        referenceHighlightPipeline = try makePipeline(vertex: "referenceHighlightVertex", fragment: "sparkleFragment", blending: true)
        let depth = MTLDepthStencilDescriptor()
        depth.depthCompareFunction = .lessEqual
        depth.isDepthWriteEnabled = true
        guard let ds = device.makeDepthStencilState(descriptor: depth) else { throw Failure.resource("depth") }
        depthState = ds
        depth.isDepthWriteEnabled = false
        depth.depthCompareFunction = .always
        guard let ss = device.makeDepthStencilState(descriptor: depth) else { throw Failure.resource("sparkle depth") }
        sparkleDepthState = ss
        super.init()
    }

    func resetClock() { lastTime = nil }

    func resetAnimation() {
        motion.reset()
        updateMotionStyle()
        grow = 1
        growVelocity = 0
        elapsed = 0
        lastTime = nil
        starBursts = style.backgroundStars && style.entranceStars && style.animationMode == .entrance
            ? [DiamondStarBurst(startTime: 0, seed: 0)] : []
        nextBurstSeed = 1
    }

    func updateMotion(at time: CFTimeInterval) {
        let dt = Float(lastTime.map { min(max(0, time - $0), 0.05) } ?? 0)
        lastTime = time
        if !reduceMotion { elapsed += dt }
        starBursts.removeAll { elapsed - $0.startTime >= DiamondStarBurst.lifetime }
        motion.step(dt: dt, speed: style.isRotating ? style.rotationSpeed : 0,
                    reduceMotion: reduceMotion, mode: style.animationMode, time: elapsed, appearance: style.appearance)
        if reduceMotion {
            grow = 1
            growVelocity = 0
        } else if style.dragGrow != 1 || grow != 1 || growVelocity != 0 {
            let target: Float = motion.isDragging ? style.dragGrow : 1
            var remaining = dt
            while remaining > 0 {
                let step = min(remaining, 1 / Float(240))
                growVelocity += ((target - grow) * 196 - 2 * style.growDamping * 14 * growVelocity) * step
                grow += growVelocity * step
                remaining = max(0, remaining - step)
            }
            if abs(grow - target) < 0.0001 && abs(growVelocity) < 0.0001 {
                grow = target
                growVelocity = 0
            }
        }
        // HDR highlights ease toward their target so they fade in and out smoothly.
        let boostTarget = highlightBoost * (highlightBoostWhileGrownOnly ? heldProgress : 1)
        appliedHighlightBoost += (boostTarget - appliedHighlightBoost) * (1 - exp(-dt / 0.25))
        pose?.yaw = motion.yaw
        pose?.pitch = motion.pitch
        pose?.heldProgress = heldProgress
    }

    /// How far the stone has grown toward `dragGrow` while held, 0...1.
    private var heldProgress: Float {
        style.dragGrow > 1 ? min(1, max(0, (grow - 1) / (style.dragGrow - 1))) : (motion.isDragging ? 1 : 0)
    }

    /// nil means the tap was ignored, false a gentle push, true a fast spin/burst.
    func tap(horizontalOffset: CGFloat, at time: CFTimeInterval) -> Bool? {
        guard !reduceMotion, !motion.isDragging,
              abs(horizontalOffset) > 20, abs(horizontalOffset) <= 180 else { return nil }
        updateMotion(at: time)
        guard let burst = motion.tap(direction: horizontalOffset < 0 ? -1 : 1,
                                     speed: style.isRotating ? style.rotationSpeed : 0,
                                     mode: style.animationMode, time: elapsed, appearance: style.appearance) else { return nil }
        if burst { addStarBurst() }
        return burst
    }

    @discardableResult
    func endDrag(velocityX: CGFloat, at time: CFTimeInterval, releaseImpulse: Float? = nil) -> Bool {
        motion.step(dt: 0, speed: style.rotationSpeed, reduceMotion: reduceMotion,
                    mode: style.animationMode, time: elapsed, appearance: style.appearance)
        motion.end(at: time)
        guard abs(velocityX) > 600, !reduceMotion else { return false }
        motion.fling(direction: velocityX < 0 ? -1 : 1, impulse: releaseImpulse)
        addStarBurst()
        return true
    }

    /// Ends a `.pressToGrow` hold: the stone keeps spinning with the swipe's velocity
    /// (converted with the same points-to-radians sensitivity as dragging) and slows down.
    func release(velocityX: CGFloat, scale: Float, at time: CFTimeInterval) {
        motion.step(dt: 0, speed: style.rotationSpeed, reduceMotion: reduceMotion,
                    mode: style.animationMode, time: elapsed, appearance: style.appearance)
        let velocity = Float(velocityX) * .pi / max(scale, 100)
        let limit = max(0, style.maxReleaseSpin)
        motion.end(at: time, releaseVelocity: reduceMotion ? 0 : min(limit, max(-limit, velocity)))
    }

    /// Ends a `.pressToGrow` touch: a quick tap (under 0.25 s and 10 pt) speeds the spin up, starting
    /// toward the tapped side; anything else lets go with the swipe's velocity.
    /// Returns whether a tap reached top speed (stars burst).
    func endPress(duration: CFTimeInterval, translation: CGSize, locationX: CGFloat, width: CGFloat,
                  velocityX: CGFloat, scale: Float, at time: CFTimeInterval) -> Bool {
        if duration < 0.25 && hypot(translation.width, translation.height) < 10 {
            return tapSpin(direction: locationX < width / 2 ? -1 : 1, at: time)
        }
        release(velocityX: velocityX, scale: scale, at: time)
        return false
    }

    /// A quick tap in `.pressToGrow`: releases the stone and adds `tapSpinStep` to its spin, keeping
    /// the current direction once it's spinning. Reaching `maxReleaseSpin` bursts stars and lets it
    /// coast for `topSpinCoast`. Returns whether the tap reached top speed.
    func tapSpin(direction: Float, at time: CFTimeInterval) -> Bool {
        release(velocityX: 0, scale: 100, at: time)
        guard !reduceMotion else { return false }
        // Build on the spin the stone had when the finger came down.
        let current = motion.spinAtPress
        let sign: Float = abs(current) > 0.5 ? (current < 0 ? -1 : 1) : direction
        let top = max(0, style.maxReleaseSpin)
        // Taps less than a second apart form a streak; its n-th tap spins at least n/tapsToTopSpin
        // of top speed, so the streak reaches top speed by its last tap even with slow tapping.
        tapStreak = time - lastTapTime < 1 ? tapStreak + 1 : 1
        lastTapTime = time
        let streakSpeed = top * Float(tapStreak) / Float(max(1, style.tapsToTopSpin))
        let speed = min(top, max(abs(current) + style.tapSpinStep, streakSpeed))
        let reachedTop = speed >= top * 0.95
        if reachedTop { tapStreak = 0 }
        motion.setSpin(sign * speed, decay: reachedTop ? style.topSpinCoast : max(style.releaseDecay, 0.05))
        if reachedTop { addStarBurst() }
        return reachedTop
    }

    /// A tap from outside the stone (e.g. on a logo it stands in for): like `tapSpin`, but built
    /// on the spin the stone has now, since no press of its own came first.
    func externalTapSpin(at time: CFTimeInterval) -> Bool {
        updateMotion(at: time)
        guard !reduceMotion else { return false }
        let current = motion.spinSpeed
        let sign: Float = current < -0.5 ? -1 : 1
        let top = max(0, style.maxReleaseSpin)
        tapStreak = time - lastTapTime < 1 ? tapStreak + 1 : 1
        lastTapTime = time
        let streakSpeed = top * Float(tapStreak) / Float(max(1, style.tapsToTopSpin))
        let speed = min(top, max(abs(current) + style.tapSpinStep, streakSpeed))
        let reachedTop = speed >= top * 0.95
        if reachedTop { tapStreak = 0 }
        motion.setSpin(sign * speed, decay: reachedTop ? style.topSpinCoast : max(style.releaseDecay, 0.05))
        if reachedTop { addStarBurst() }
        return reachedTop
    }

    func spin(_ velocity: Float, decay: Float = 0.7) {
        guard !reduceMotion else { return }
        updateMotion(at: CACurrentMediaTime())
        motion.spin(velocity, decay: decay)
    }

    func emitStarBurst() {
        guard !reduceMotion else { return }
        updateMotion(at: CACurrentMediaTime())
        addStarBurst()
    }

    private func addStarBurst() {
        guard style.backgroundStars else { return }
        if starBursts.count >= 3 { starBursts.removeFirst() }
        starBursts.append(DiamondStarBurst(startTime: elapsed, seed: nextBurstSeed))
        nextBurstSeed = (nextBurstSeed + 1) % 65536
    }

    private static func makePipeline(device: MTLDevice, library: MTLLibrary, sampleCount: Int,
                                     colorPixelFormat: MTLPixelFormat,
                                     vertex: String, fragment: String, blending: Bool) throws -> MTLRenderPipelineState {
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = "GramDiamond • \(fragment)"
        guard let vertexFunction = library.makeFunction(name: vertex),
              let fragmentFunction = library.makeFunction(name: fragment) else {
            throw Failure.resource("\(vertex) / \(fragment)")
        }
        descriptor.vertexFunction = vertexFunction
        descriptor.fragmentFunction = fragmentFunction
        descriptor.rasterSampleCount = sampleCount
        descriptor.colorAttachments[0].pixelFormat = colorPixelFormat
        descriptor.depthAttachmentPixelFormat = .depth32Float
        if blending {
            let attachment = descriptor.colorAttachments[0]!
            attachment.isBlendingEnabled = true
            attachment.sourceRGBBlendFactor = .one
            attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
            attachment.sourceAlphaBlendFactor = .one
            attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        }
        return try device.makeRenderPipelineState(descriptor: descriptor)
    }

    private func lens(source: DiamondRefractionSource?, strength: Float, yaw: Float,
                      uniforms: Uniforms, pixelsPerPoint: Float, lightBackground: Bool) -> Lens? {
        guard let source, let pipeline = self.lensPipeline else { return nil }
        // Prepare once when the field supplies its glyph, before the first press.
        let vertices = self.lensVertices
        guard strength > 0.001, !source.rect.isEmpty, pixelsPerPoint > 0 else { return nil }
        let halfSize = SIMD2(uniforms.viewport.x, uniforms.viewport.y) / (2 * pixelsPerPoint)
        let transform = uniforms.projection * uniforms.model
        func project(_ vertex: SIMD4<Float>) -> SIMD2<Float> {
            let p = transform * vertex
            return SIMD2(p.x, -p.y) / p.w * halfSize * 0.96
        }
        var points = vertices.map(project)
        // The stone may be off the view's center (grow shift, float), so bend around its own center.
        // Use its projected origin and farthest vertex: unlike the hull's centroid, they change smoothly
        // as the stone turns, so the distortion doesn't jitter.
        let center = project(SIMD4(0, 0, 0, 1))
        let radius = points.reduce(Float(0)) { max($0, simd_length($1 - center)) }
        points.sort { $0.x != $1.x ? $0.x < $1.x : $0.y < $1.y }
        func cross(_ origin: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float {
            return (a.x - origin.x) * (b.y - origin.y) - (a.y - origin.y) * (b.x - origin.x)
        }
        var lower: [SIMD2<Float>] = []
        var upper: [SIMD2<Float>] = []
        for point in points {
            while lower.count >= 2 && cross(lower[lower.count - 2], lower[lower.count - 1], point) <= 0 { lower.removeLast() }
            lower.append(point)
        }
        for point in points.reversed() {
            while upper.count >= 2 && cross(upper[upper.count - 2], upper[upper.count - 1], point) <= 0 { upper.removeLast() }
            upper.append(point)
        }
        var hull = Array(lower.dropLast())
        hull.append(contentsOf: upper.dropLast())
        guard hull.count >= 3 else { return nil }
        // Bound both the fragment loop and the inline Metal buffer size.
        if hull.count > 128 {
            hull = (0 ..< 128).map { hull[$0 * hull.count / 128] }
        }
        var edges: [SIMD4<Float>] = []
        edges.reserveCapacity(hull.count)
        for i in hull.indices {
            let a = hull[i], b = hull[(i + 1) % hull.count]
            let d = b - a
            let normal = SIMD2(-d.y, d.x) / max(simd_length(d), 0.0001)
            edges.append(SIMD4(normal.x, normal.y, -simd_dot(normal, a), 0))
        }
        let rect = source.rect
        return Lens(pipeline: pipeline, texture: source.texture,
            uniforms: LensUniforms(
                rect: SIMD4(Float(rect.minX), Float(rect.minY), Float(rect.width), Float(rect.height)),
                uv: source.uv,
                viewport: SIMD4(uniforms.viewport.x * 0.5, uniforms.viewport.y * 0.5, pixelsPerPoint, Float(edges.count)),
                parameters: SIMD4(min(1, strength), yaw, radius, source.mode == .color ? 2 : (lightBackground ? 1 : 0)),
                center: SIMD4(center.x, center.y, 0, 0),
                tint: source.backgroundColor.map { SIMD4($0, 1) } ?? .zero),
            edges: edges)
    }

    func uniforms(size: CGSize, time: Float) -> Uniforms {
        uniforms(size: size, time: time, motion: motion, style: style,
                 grow: grow * interactionScale, pixelsPerPoint: pixelsPerPoint, reduceMotion: reduceMotion)
    }

    private func uniforms(size: CGSize, time: Float, motion: DiamondMotion, style: DiamondStyle,
                          grow: Float, pixelsPerPoint: Float, reduceMotion: Bool) -> Uniforms {
        let model = DiamondMath.rotation(x: motion.pitch, y: motion.yaw)
        let horizontalScale: Float = style.widthCompensation
            ? silhouette.horizontalScale(yaw: motion.yaw, pitch: motion.pitch) : 1
        let zoom: Float
        if style.widthPoints > 0 && size.width > 0 && size.height > 0 {
            let aspect = Float(size.width / size.height)
            let base = style.widthPoints * pixelsPerPoint * 1.52 * max(aspect, 1) / Float(size.width)
            zoom = min(2.4, max(0.05, motion.zoom * base * grow))
        } else if style.dragGrow != 1 || grow != 1 {
            zoom = min(2.4, max(0.05, motion.zoom * style.zoom * grow))
        } else {
            zoom = min(1.6, max(0.6, motion.zoom * style.zoom))
        }
        var projection = DiamondMath.projection(aspect: Float(size.width / max(size.height, 1)),
                                               zoom: zoom)
        projection.columns.0.x *= horizontalScale
        var shift = style.growShift * (grow - 1)
        if style.floatAmplitude != 0 && style.floatPeriod > 0 && !reduceMotion {
            // Idle float, faded out as the stone grows while held.
            shift += style.floatAmplitude * sin(2 * .pi * time / style.floatPeriod) * (1 - heldProgress)
        }
        if shift != 0 && size.height > 0 {
            let dy = -2 * shift * pixelsPerPoint / Float(size.height)
            projection.columns.0.y += dy * projection.columns.0.w
            projection.columns.1.y += dy * projection.columns.1.w
            projection.columns.2.y += dy * projection.columns.2.w
            projection.columns.3.y += dy * projection.columns.3.w
        }
        let shiftX = style.growShiftX * (grow - 1)
        if shiftX != 0 && size.width > 0 {
            let dx = 2 * shiftX * pixelsPerPoint / Float(size.width)
            projection.columns.0.x += dx * projection.columns.0.w
            projection.columns.1.x += dx * projection.columns.1.w
            projection.columns.2.x += dx * projection.columns.2.w
            projection.columns.3.x += dx * projection.columns.3.w
        }
        let animationTime = reduceMotion ? 0 : DiamondEntrance.highlightTime(
            at: time, entrance: style.animationMode == .entrance)
        let sparkle: DiamondSparkleAnimation.State
        let mainSparkle: DiamondSparkleAnimation.MainPlacement
        if style.mainSparkleOnRotation {
            sparkle = motion.rotationSparkle.state
            mainSparkle = DiamondSparkleAnimation.mainPlacement(model: model, rotationTriggered: true)
        } else {
            sparkle = DiamondSparkleAnimation.state(time: animationTime, appearance: style.appearance)
            let lookAhead: Float = 1 / 120
            var nextMotion = motion
            nextMotion.step(dt: lookAhead, speed: style.isRotating ? style.rotationSpeed : 0,
                            reduceMotion: reduceMotion, mode: style.animationMode, time: time + lookAhead, appearance: style.appearance)
            let yawDelta = atan2(sin(nextMotion.yaw - motion.yaw), cos(nextMotion.yaw - motion.yaw))
            let angularSpeed = simd_length(SIMD2(yawDelta, nextMotion.pitch - motion.pitch)) / lookAhead
            mainSparkle = DiamondSparkleAnimation.mainPlacement(model: model, angularSpeed: angularSpeed)
        }
        let light = DiamondLightAnimation.state(time: animationTime)
        let flashes = style.appearance == .white && style.animationMode == .reference && style.sparkles && !reduceMotion
            ? DiamondReferenceHighlights.facetFlashes(at: animationTime) : (.zero, .zero)
        return Uniforms(model: model,
                        projection: projection,
                        inverseModel: model.transpose,
                        parameters: SIMD4(animationTime, min(1, max(0, style.refraction)), max(0, style.brightness),
                                          style.sparkles && !reduceMotion ? 1 : 0),
                        viewport: SIMD4(Float(size.width), Float(size.height), Float(planeCount), 0),
                        sparkleShape: sparkle.shape,
                        sparkleHalo: SIMD4(sparkle.haloScale, mainSparkle.faceRotation,
                                          horizontalScale, mainSparkle.visibility),
                        crownGradient: light.crown, pavilionGradient: light.pavilion, lightSweep: light.sweep,
                        facetProjection: facetProjection,
                        crownSweep: light.crownSweep, rightCrownSweep: light.rightCrownSweep,
                        leftCrownSweep: light.leftCrownSweep, pavilionSweep: light.pavilionSweep,
                        rightPavilionSweep: light.rightPavilionSweep, leftPavilionSweep: light.leftPavilionSweep,
                        appearance: SIMD4(Float(style.appearance.rawValue), min(1, max(0, style.whiten)), max(0, appliedHighlightBoost), 0),
                        referenceCrownFlash: flashes.0, referencePavilionFlash: flashes.1)
    }

    func encode(encoder: MTLRenderCommandEncoder, size: CGSize, time: Float,
                onlySparkles: Bool = false, onlyMainSparkle: Bool = false) {
        let renderStone = !onlySparkles && !onlyMainSparkle
        let grow = grow * interactionScale
        var u = uniforms(size: size, time: time, motion: motion, style: style, grow: grow, pixelsPerPoint: pixelsPerPoint, reduceMotion: reduceMotion)
        u.viewport.w = onlySparkles ? 1 : 0
        let lens = self.lens(source: refractionSource, strength: refractionStrength, yaw: motion.yaw, uniforms: u, pixelsPerPoint: pixelsPerPoint, lightBackground: lightBackground)
        let stonePipeline: MTLRenderPipelineState
        if let lens {
            stonePipeline = lens.pipeline
        } else if style.whiten > 0, let glassPipeline {
            stonePipeline = glassPipeline
        } else {
            stonePipeline = pipeline
            u.appearance.y = 0
        }
        if renderStone && style.backgroundStars && style.starOpacity > 0.001 && !reduceMotion, let starPipeline = self.starPipeline {
            let entrance = style.animationMode == .entrance
            var stars = StarUniforms(
                projection: DiamondMath.projection(aspect: Float(size.width/max(size.height,1)), zoom: max(0.2, style.starZoom), perspective: false),
                animation: SIMD4(0, DiamondEntrance.particleTime(at:time,entrance:entrance),
                                 0, lightBackground ? 1 : 0),
                layout: SIMD4(Float(size.width),Float(size.height),Float(DiamondEntrance.steadyStarCount),0),
                appearance: u.appearance,
                tint: SIMD4(max(0, style.starBrightness), min(1, max(0, style.starOpacity)), max(0.05, style.starEmission), 0))
            encoder.setCullMode(.none)
            encoder.setDepthStencilState(sparkleDepthState)
            encoder.setRenderPipelineState(starPipeline)
            if style.steadyStars {
                encoder.setVertexBytes(&stars,length:MemoryLayout<StarUniforms>.stride,index:0)
                encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:6,
                    instanceCount:DiamondEntrance.steadyStarCount)
            }
            for burst in starBursts where time >= burst.startTime && time - burst.startTime < DiamondStarBurst.lifetime {
                stars.animation.x = time - burst.startTime
                stars.animation.z = 1
                stars.layout.w = Float(burst.seed)
                encoder.setVertexBytes(&stars,length:MemoryLayout<StarUniforms>.stride,index:0)
                let count = Int(Float(DiamondEntrance.burstStarCount) * min(1, max(0, style.burstSize)))
                encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:6,
                    instanceCount:max(count, 1),baseInstance:DiamondEntrance.steadyStarCount)
            }
        }
        encoder.setFrontFacing(.counterClockwise)
        encoder.setCullMode(.back)
        encoder.setRenderPipelineState(stonePipeline)
        encoder.setDepthStencilState(depthState)
        encoder.setVertexBuffer(vertexBuffer, offset: 0, index: 0)
        encoder.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setVertexBuffer(planeBuffer, offset: 0, index: 2)
        encoder.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setFragmentBuffer(planeBuffer, offset: 0, index: 2)
        if var lens {
            encoder.setFragmentBytes(&lens.uniforms, length: MemoryLayout<LensUniforms>.stride, index: 3)
            lens.edges.withUnsafeBufferPointer { buffer in
                if let base = buffer.baseAddress {
                    encoder.setFragmentBytes(base, length: buffer.count * MemoryLayout<SIMD4<Float>>.stride, index: 4)
                }
            }
            encoder.setFragmentTexture(lens.texture, index: 0)
        }
        if renderStone { encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertexCount) }
        if style.sparkles && !reduceMotion {
            encoder.setCullMode(.none)
            encoder.setRenderPipelineState(sparklePipeline)
            encoder.setDepthStencilState(sparkleDepthState)
            encoder.setVertexBuffer(sparkleAnchorBuffer, offset: 0, index: 3)
            encoder.setVertexBuffer(mainSparkleBuffer, offset: 0, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: mainSparkleVertexCount)
            if !onlyMainSparkle && !onlySparkles && style.animationMode == .reference {
                encoder.setRenderPipelineState(referenceHighlightPipeline)
                func draw(_ instances: [DiamondSparkleGeometry.HighlightInstance], buffer: MTLBuffer, vertexCount: Int) {
                    guard !instances.isEmpty else { return }
                    encoder.setVertexBuffer(buffer, offset: 0, index: 0)
                    instances.withUnsafeBytes { bytes in
                        encoder.setVertexBytes(bytes.baseAddress!, length: bytes.count, index: 3)
                    }
                    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertexCount,
                                           instanceCount: instances.count)
                }
                let highlights = style.appearance == .white ? whiteReferenceHighlights : referenceHighlights
                draw(highlights.smallInstances(at: time), buffer: smallSparkleBuffer, vertexCount: smallSparkleVertexCount)
                draw(highlights.streakInstances(at: time), buffer: streakBuffer, vertexCount: streakVertexCount)
            } else if !onlyMainSparkle {
                encoder.setVertexBuffer(smallSparkleBuffer, offset: 0, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: smallSparkleVertexCount,
                                       instanceCount: 7, baseInstance: 1)
            }
        }
    }
    func draw(in view: MTKView) {
        // A stone on a screen the navigation hid (`isHidden` on an ancestor, e.g. a chat covered by
        // the profile) must not ask for a drawable: a hidden `CAMetalLayer` doesn't hand drawables
        // back, so `currentDrawable` blocked the main thread up to a second per frame.
        guard Self.isOnScreen(view) else { return }
        guard view.drawableSize.width > 0, view.drawableSize.height > 0,
              let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let command = queue.makeCommandBuffer(), let encoder = command.makeRenderCommandEncoder(descriptor: pass)
        else { return }
        updateMotion(at: CACurrentMediaTime())
        pixelsPerPoint = Float(view.drawableSize.width / max(view.bounds.width, 1))
        encode(encoder: encoder, size: view.drawableSize, time: elapsed)
        encoder.endEncoding()
        command.present(drawable)
        command.commit()
        frameObserver?(reduceMotion ? 0 : elapsed)
    }

    private static func isOnScreen(_ view: UIView) -> Bool {
        guard view.window != nil else { return false }
        var current: UIView? = view
        while let v = current {
            if v.isHidden || v.alpha < 0.01 { return false }
            current = v.superview
        }
        return true
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
}
