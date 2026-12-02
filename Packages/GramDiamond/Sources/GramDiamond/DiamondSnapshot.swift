import CoreGraphics
import Metal

/// Renders single frames of the stone offscreen, e.g. for an app icon or a static placeholder.
public enum GramDiamondSnapshot {
    /// Renders the stone on a transparent background.
    /// - Parameters:
    ///   - size: Image size in points; the stone is laid out as in a `GramDiamondView` of this size.
    ///   - scale: Pixels per point.
    ///   - yaw: Rotation around the vertical axis, in radians.
    ///   - refractionSource: Optional backdrop, as for `GramDiamondView.refractionSource`.
    @MainActor
    public static func image(style: DiamondStyle, size: CGSize, scale: CGFloat, yaw: Float = 0,
                             refractionSource: DiamondRefractionSource? = nil,
                             refractionStrength: Float = 0) -> CGImage? {
        let width = Int((size.width * scale).rounded()), height = Int((size.height * scale).rounded())
        guard width > 0, height > 0, let device = MTLCreateSystemDefaultDevice() else { return nil }
        let sampleCount = device.supportsTextureSampleCount(4) ? 4 : 1
        guard let renderer = try? DiamondRenderer(device: device, sampleCount: sampleCount),
              let queue = device.makeCommandQueue()
        else { return nil }

        var still = style
        still.isRotating = false
        still.animationMode = .continuous
        still.backgroundStars = false
        renderer.style = still
        renderer.reduceMotion = true
        renderer.pixelsPerPoint = Float(scale)
        renderer.refractionSource = refractionSource
        renderer.refractionStrength = refractionStrength
        renderer.motion.nudgeYaw(by: yaw)

        func texture(_ format: MTLPixelFormat, samples: Int, storage: MTLStorageMode) -> MTLTexture? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: format, width: width, height: height, mipmapped: false)
            descriptor.textureType = samples > 1 ? .type2DMultisample : .type2D
            descriptor.sampleCount = samples
            descriptor.usage = .renderTarget
            descriptor.storageMode = storage
            return device.makeTexture(descriptor: descriptor)
        }
        guard let output = texture(.bgra8Unorm, samples: 1, storage: .shared),
              let depth = texture(.depth32Float, samples: sampleCount, storage: .private)
        else { return nil }
        let color = sampleCount > 1 ? texture(.bgra8Unorm, samples: sampleCount, storage: .private) : output
        guard let color else { return nil }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = color
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        if sampleCount > 1 {
            pass.colorAttachments[0].resolveTexture = output
            pass.colorAttachments[0].storeAction = .multisampleResolve
        } else {
            pass.colorAttachments[0].storeAction = .store
        }
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare

        guard let command = queue.makeCommandBuffer(),
              let encoder = command.makeRenderCommandEncoder(descriptor: pass)
        else { return nil }
        renderer.encode(encoder: encoder, size: CGSize(width: width, height: height), time: 0)
        encoder.endEncoding()
        command.commit()
        command.waitUntilCompleted()

        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        output.getBytes(&pixels, bytesPerRow: bytesPerRow,
                        from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        // BGRA8 with premultiplied alpha, as the stone is rendered.
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue
                | CGBitmapInfo.byteOrder32Little.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
