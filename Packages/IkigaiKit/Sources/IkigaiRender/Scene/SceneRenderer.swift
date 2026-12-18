import AppKit
import CoreImage
import IkigaiAudio
import IkigaiCore
import Metal
import MetalKit

/// One image layer of a scene.
public struct SceneLayer {
    public enum Effect: Int32 { case none = 0, sway = 1, ripple = 2, wave = 3, shake = 4, scroll = 5 }

    public var texture: MTLTexture
    /// 0 stays still; 1 moves most with the mouse.
    public var depth: Float
    public var effect: Effect
    /// Red channel scales the effect per pixel; nil means everywhere.
    public var mask: MTLTexture?
    /// The part of the image (in 0...1 texture coordinates, origin top-left) that has visible pixels.
    /// Only this rectangle is drawn, so a mostly transparent layer costs only what it covers.
    public var bounds: CGRect
    /// A blurred copy of the layer drawn additively on top, pulsing gently; nil for no glow.
    public var glowTexture: MTLTexture?
    public var glow: Float
    /// Position (fractions of the screen, y down) and size around the screen's centre, as in the scene file.
    public var offset: SIMD2<Float>
    public var scale: Float
    /// Where the picture has visible pixels, for picking it with the pointer; nil when not measured.
    public var alpha: AlphaMap?
    public var shows: SceneDocument.Shows

    public init(texture: MTLTexture, depth: Float, effect: Effect = .none, mask: MTLTexture? = nil,
                bounds: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1), glowTexture: MTLTexture? = nil, glow: Float = 0,
                offset: SIMD2<Float> = .zero, scale: Float = 1, alpha: AlphaMap? = nil, shows: SceneDocument.Shows = .always) {
        self.texture = texture
        self.depth = depth
        self.effect = effect
        self.mask = mask
        self.bounds = bounds
        self.glowTexture = glowTexture
        self.glow = glow
        self.offset = offset
        self.scale = scale
        self.alpha = alpha
        self.shows = shows
    }

    /// A Gaussian-blurred copy, for depth of field and glow; done once at load, on the GPU through Core Image.
    public static func blurred(_ image: CGImage, radius: Double, using context: CIContext) throws -> CGImage {
        let input = CIImage(cgImage: image)
        let output = input.clampedToExtent().applyingGaussianBlur(sigma: radius).cropped(to: input.extent)
        guard let result = context.createCGImage(output, from: input.extent) else { throw CocoaError(.fileReadCorruptFile) }
        return result
    }

    /// A scene's brightness, contrast and saturation baked into a layer image once at load, since a grade
    /// never changes while a scene plays; 1 leaves the image as it is.
    public static func graded(_ image: CGImage, brightness: Double, contrast: Double, saturation: Double,
                              using context: CIContext) throws -> CGImage {
        guard brightness != 1 || contrast != 1 || saturation != 1 else { return image }
        let input = CIImage(cgImage: image)
        let b = CGFloat(brightness)
        let output = input
            .applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: b, y: 0, z: 0, w: 0),
                                                          "inputGVector": CIVector(x: 0, y: b, z: 0, w: 0),
                                                          "inputBVector": CIVector(x: 0, y: 0, z: b, w: 0)])
            .applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: contrast, kCIInputSaturationKey: saturation])
        guard let result = context.createCGImage(output, from: input.extent) else { throw CocoaError(.fileReadCorruptFile) }
        return result
    }

    /// The rectangle of an image with any visible pixels, padded so effects that move pixels
    /// (sway, ripple) aren't clipped.
    public static func visibleBounds(of image: CGImage, padding: CGFloat = 0.02) -> CGRect {
        AlphaMap(of: image)?.bounds(padding: padding) ?? CGRect(x: 0, y: 0, width: 1, height: 1)
    }
}

/// A small copy of a picture's alpha channel, measured once at load: where it has visible pixels.
public struct AlphaMap: Sendable {
    static let width = 256, height = 160
    /// Rows run top to bottom.
    let values: [UInt8]

    public init?(of image: CGImage) {
        let (w, h) = (Self.width, Self.height)
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue),
              let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        values = Array(UnsafeBufferPointer(start: data, count: w * h))
    }

    /// Whether the picture is solid enough at a point (0...1, origin top-left) to be what the pointer is on;
    /// soft edges and faint haze below about 10% don't count.
    public func isVisible(at point: CGPoint) -> Bool {
        guard (0..<1).contains(point.x), (0..<1).contains(point.y) else { return false }
        return values[Int(point.y * CGFloat(Self.height)) * Self.width + Int(point.x * CGFloat(Self.width))] > 25
    }

    /// The rectangle with any visible pixels, padded; empty when there are none.
    func bounds(padding: CGFloat) -> CGRect {
        let (w, h) = (Self.width, Self.height)
        var (minX, minY, maxX, maxY) = (w, h, -1, -1)
        for y in 0..<h { for x in 0..<w where values[y * w + x] > 2 {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        } }
        guard maxX >= 0 else { return .zero }
        let rect = CGRect(x: CGFloat(minX) / CGFloat(w), y: CGFloat(minY) / CGFloat(h),
                          width: CGFloat(maxX - minX + 1) / CGFloat(w), height: CGFloat(maxY - minY + 1) / CGFloat(h))
        return rect.insetBy(dx: -padding, dy: -padding).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }
}

/// Draws a layered scene: image layers with masked effects and mouse parallax, then GPU particles.
/// Phase 2 spike: the smallest renderer that exercises the real costs.
@MainActor public final class SceneRenderer: NSObject, MTKViewDelegate {
    public let device: MTLDevice
    public var layers: [SceneLayer]
    public var particleCount: Int
    /// 0 snow, 1 rain, 2 dust, 3 petals, 4 embers.
    public var particleStyle: Int32 = 0
    /// 0...1, the strength of the light that follows the pointer while it's over this view.
    public var pointerLight: Float = 0
    /// Brightness and saturation the scene reaches at night; 1 leaves it as it is.
    public var night = SIMD2<Float>(1, 1)
    /// 0...1, how strongly the scene moves with the music; the host decides whether anything is listening.
    public var music: Float = 0
    /// A fixed daylight level (1 day, 0 night) instead of the clock, for previewing in the Studio.
    public var daylightOverride: Double?
    /// Called on a Metal completion thread with each frame's GPU time in seconds.
    public var onFrameCompleted: (@Sendable (_ gpuSeconds: Double) -> Void)?

    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let glowPipeline: MTLRenderPipelineState
    private let particlePipeline: MTLRenderPipelineState
    private let blankMask: MTLTexture
    private let start = CACurrentMediaTime()
    private var parallax = SIMD2<Float>(0, 0)
    private var pointer = SIMD2<Float>(0.5, 0.5)
    /// The pointer light as drawn: fades in when the pointer arrives and out when it leaves.
    private var light: Float = 0
    /// Click ripples still spreading: where (0...1, y down) and when they started.
    private var ripples: [(point: SIMD2<Float>, start: Double)] = []
    private static let rippleLife = 2.0, maxRipples = 4
    /// Bass, mid and treble as drawn: they jump up with a beat and settle more slowly, so the scene pulses.
    private var heard = SIMD3<Float>(0, 0, 0)
    private var clockDaylight = 1.0
    private var clockChecked = -Double.infinity

    // Field order and types mirror the structs in SceneShaders.
    private struct LayerUniforms {
        var bounds: SIMD4<Float>, parallax: SIMD2<Float>, time: Float, depth: Float, overscan: Float, effect: Int32, glow: Float
        var offset: SIMD2<Float>, scale: Float, opacity: Float, tone: SIMD2<Float>
    }
    private struct FrameUniforms {
        var position: SIMD2<Float>, light: Float, aspect: Float, viewport: SIMD2<Float>, rippleCount: Int32
        var ripples: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) = (.zero, .zero, .zero, .zero)
        var music = SIMD4<Float>(0, 0, 0, 0)
    }
    private struct ParticleUniforms {
        var parallax: SIMD2<Float>, time: Float, aspect: Float, size: Float, style: Int32
    }

    public init(device: MTLDevice, layers: [SceneLayer], particleCount: Int) throws {
        guard let queue = device.makeCommandQueue() else { throw CocoaError(.featureUnsupported) }
        self.device = device
        self.queue = queue
        self.layers = layers
        self.particleCount = particleCount

        let library = try device.makeLibrary(source: SceneShaders.source, options: nil)
        func pipeline(_ vertex: String, _ fragment: String, additive: Bool = false) throws -> MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: vertex)
            descriptor.fragmentFunction = library.makeFunction(name: fragment)
            let color = descriptor.colorAttachments[0]!
            color.pixelFormat = .bgra8Unorm
            color.isBlendingEnabled = true  // premultiplied alpha over, or light added on top
            color.sourceRGBBlendFactor = .one
            color.sourceAlphaBlendFactor = .one
            color.destinationRGBBlendFactor = additive ? .one : .oneMinusSourceAlpha
            color.destinationAlphaBlendFactor = additive ? .one : .oneMinusSourceAlpha
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }
        self.pipeline = try pipeline("layer_vertex", "layer_fragment")
        self.glowPipeline = try pipeline("layer_vertex", "glow_fragment", additive: true)
        self.particlePipeline = try pipeline("particle_vertex", "particle_fragment")

        let white = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: 1, height: 1, mipmapped: false)
        guard let blank = device.makeTexture(descriptor: white) else { throw CocoaError(.featureUnsupported) }
        var one: UInt8 = 255
        blank.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &one, bytesPerRow: 1)
        self.blankMask = blank
        super.init()
    }

    /// Sets up a view for this renderer: 30 fps, no continuous redraw beyond that, black under the scene.
    public func attach(to view: MTKView, fps: Int = 30) {
        view.device = device
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.preferredFramesPerSecond = fps
        view.enableSetNeedsDisplay = false
        view.delegate = self
    }

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    /// Starts a ripple at a point of the view (0...1, origin top-left); the oldest gives way past four.
    public func ripple(at point: CGPoint) {
        ripples.append((SIMD2(Float(point.x), Float(point.y)), CACurrentMediaTime()))
        if ripples.count > Self.maxRipples { ripples.removeFirst() }
    }

    public func draw(in view: MTKView) {
        updateParallax(for: view)
        var frame = followPointer(in: view)
        frame.music = listen()
        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass)
        else { return }
        let time = Float(CACurrentMediaTime() - start)
        let daylight = currentDaylight()
        let nightTone = SIMD2<Float>(1, 1) + (night - SIMD2<Float>(1, 1)) * Float(1 - daylight)

        var current: MTLRenderPipelineState?  // switch state only when it changes
        let opacities = SceneDocument.Shows.opacities(layers.map(\.shows), daylight: daylight)
        for (layer, opacity) in zip(layers, opacities.map(Float.init)) where !layer.bounds.isEmpty {
            guard opacity > 0.002 else { continue }  // a day layer at night, or the other way round
            let b = layer.bounds
            var uniforms = LayerUniforms(bounds: SIMD4(Float(b.minX), Float(b.minY), Float(b.maxX), Float(b.maxY)),
                                         parallax: parallax, time: time, depth: layer.depth,
                                         overscan: Float(SceneDocument.Layer.overscan(depth: Double(layer.depth))),
                                         effect: layer.effect.rawValue, glow: layer.glow, offset: layer.offset, scale: layer.scale,
                                         opacity: opacity, tone: layer.shows == .night ? SIMD2(1, 1) : nightTone)
            if current !== pipeline { encoder.setRenderPipelineState(pipeline); current = pipeline }
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<LayerUniforms>.stride, index: 0)
            encoder.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<LayerUniforms>.stride, index: 0)
            encoder.setFragmentBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 1)
            encoder.setFragmentTexture(layer.texture, index: 0)
            encoder.setFragmentTexture(layer.mask ?? blankMask, index: 1)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)

            if let glowTexture = layer.glowTexture, layer.glow > 0 {
                // The bloom spreads past the layer's pixels, so its quad is wider than the layer's.
                let g = b.insetBy(dx: -0.08, dy: -0.08).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
                uniforms.bounds = SIMD4(Float(g.minX), Float(g.minY), Float(g.maxX), Float(g.maxY))
                encoder.setRenderPipelineState(glowPipeline); current = glowPipeline
                encoder.setVertexBytes(&uniforms, length: MemoryLayout<LayerUniforms>.stride, index: 0)
                encoder.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 1)
                encoder.setFragmentBytes(&uniforms, length: MemoryLayout<LayerUniforms>.stride, index: 0)
                encoder.setFragmentBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 1)
                encoder.setFragmentTexture(glowTexture, index: 0)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            }
        }

        if particleCount > 0 {
            let size = view.drawableSize
            var uniforms = ParticleUniforms(parallax: parallax, time: time,
                                            aspect: Float(size.width / max(size.height, 1)), size: 0.006, style: particleStyle)
            encoder.setRenderPipelineState(particlePipeline)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<ParticleUniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: particleCount)
        }
        encoder.endEncoding()

        if let report = onFrameCompleted {
            buffer.addCompletedHandler { buffer in report(buffer.gpuEndTime - buffer.gpuStartTime) }
        }
        buffer.present(drawable)
        buffer.commit()
    }

    /// The time of day as daylight (1 day, 0 night). The clock moves slowly, so it's read every half minute.
    private func currentDaylight() -> Double {
        if let daylightOverride { return daylightOverride }
        let now = CACurrentMediaTime()
        if now - clockChecked > 30 {
            clockDaylight = SceneDocument.daylight(at: Date())
            clockChecked = now
        }
        return clockDaylight
    }

    /// Eases toward the mouse's position on this view's screen; no permissions needed.
    private func updateParallax(for view: MTKView) {
        guard let frame = view.window?.screen?.frame else { return }
        let mouse = NSEvent.mouseLocation
        let target = SIMD2<Float>(Float(max(-1, min(1, (mouse.x - frame.midX) / (frame.width / 2)))),
                                  Float(max(-1, min(1, (mouse.y - frame.midY) / (frame.height / 2)))))
        parallax += (target - parallax) * 0.08
    }

    /// Where the pointer is on this view, the light faded toward on or off, and the ripples still spreading.
    /// The music's levels, smoothed, with the scene's strength; all zero when the scene doesn't follow music.
    private func listen() -> SIMD4<Float> {
        guard music > 0 else { heard = .zero; return .zero }
        let levels = MusicListener.shared.levels
        let target = SIMD3(levels.bass, levels.mid, levels.treble)
        let rate = SIMD3<Float>(repeating: 0.15).replacing(with: 0.6, where: target .> heard)  // fast up, slow down
        heard += (target - heard) * rate
        return SIMD4(heard, music)
    }

    private func followPointer(in view: MTKView) -> FrameUniforms {
        let now = CACurrentMediaTime()
        ripples.removeAll { now - $0.start > Self.rippleLife }
        var target: Float = 0
        if pointerLight > 0, let window = view.window, view.bounds.width > 0, view.bounds.height > 0 {
            let p = view.convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
            let at = SIMD2(Float(p.x / view.bounds.width), Float(view.isFlipped ? p.y / view.bounds.height : 1 - p.y / view.bounds.height))
            if (0...1).contains(at.x), (0...1).contains(at.y) {
                // Jump to the pointer when the light comes back on, rather than sliding over from where it left.
                pointer = light < 0.01 ? at : pointer + (at - pointer) * 0.5
                target = pointerLight
            }
        }
        light += (target - light) * 0.15
        if light < 0.002 { light = 0 }
        let size = view.drawableSize
        var uniforms = FrameUniforms(position: pointer, light: light, aspect: Float(size.width / max(size.height, 1)),
                                       viewport: SIMD2(Float(size.width), Float(size.height)), rippleCount: Int32(ripples.count))
        withUnsafeMutableBytes(of: &uniforms.ripples) { slots in
            for (i, ripple) in ripples.enumerated() {
                slots.storeBytes(of: SIMD4(ripple.point.x, ripple.point.y, Float(now - ripple.start), 0),
                                 toByteOffset: i * MemoryLayout<SIMD4<Float>>.stride, as: SIMD4<Float>.self)
            }
        }
        return uniforms
    }
}
