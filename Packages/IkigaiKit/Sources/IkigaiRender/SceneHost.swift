import AppKit
import CoreImage
import IkigaiAudio
import IkigaiCore
import ImageIO
import MetalKit
import OSLog

/// Plays a scene wallpaper with the Metal scene renderer. Starts paused; the desktop (or the Studio) decides when it plays.
@MainActor public final class SceneHost: WallpaperHost {
    public var view: NSView { metalView }
    private let metalView = MTKView()
    private let renderer: SceneRenderer
    /// What the loaded textures were made from; a change here needs a rebuild, anything else applies live.
    private let textureKey: [String]
    /// The mask each layer has loaded; masks are small, so a changed one is swapped in place.
    private var masks: [URL?]
    private let loader: MTKTextureLoader
    private var ripples: Bool
    private var playing = false
    /// Whether this host is one of the music listener's users; true only while it plays a scene that follows music.
    private var listening = false

    /// Nil when the scene can't be loaded or Metal isn't available; the desktop then shows nothing there.
    public convenience init?(entry: URL, package: URL) {
        guard let scene = try? SceneDocument.load(entry: entry, package: package) else {
            Logger(subsystem: "com.invaliderrors.ikigai", category: "scene").error("Scene not loaded: \(entry.path)")
            return nil
        }
        self.init(scene: scene)
    }

    // shortcut: decodes the layer images on the main thread when a scene is shown (a few hundred ms for large
    // scenes) and each screen loads its own copy; move to a shared async texture cache when scenes get bigger.
    public init?(scene: SceneDocument.Resolved) {
        do {
            guard let device = MTLCreateSystemDefaultDevice() else { throw CocoaError(.featureUnsupported) }
            let loader = MTKTextureLoader(device: device)
            let images = CIContext(mtlDevice: device)
            func texture(_ image: CGImage) throws -> MTLTexture { try loader.newTexture(cgImage: image, options: [.SRGB: false]) }
            // Blur, glow and the grade are made once here, so they cost nothing per frame.
            let layers = try scene.layers.map { layer in
                var image = try Self.cgImage(at: layer.image)
                image = try SceneLayer.graded(image, brightness: scene.grade.brightness, contrast: scene.grade.contrast,
                                              saturation: scene.grade.saturation, using: images)
                if layer.blur > 0 { image = try SceneLayer.blurred(image, radius: layer.blur * 30, using: images) }
                let alpha = AlphaMap(of: image)
                var bounds = alpha?.bounds(padding: 0.02) ?? CGRect(x: 0, y: 0, width: 1, height: 1)
                if layer.effect == .scroll { bounds = CGRect(x: 0, y: bounds.minY, width: 1, height: bounds.height) }  // content wraps sideways
                return SceneLayer(texture: try texture(image), depth: Float(layer.depth), effect: SceneLayer.Effect(layer.effect),
                                  mask: try layer.mask.map { try texture(try Self.cgImage(at: $0)) }, bounds: bounds,
                                  glowTexture: layer.glow > 0 ? try texture(try SceneLayer.blurred(image, radius: 40, using: images)) : nil,
                                  glow: Float(layer.glow), offset: SIMD2(Float(layer.x), Float(layer.y)), scale: Float(layer.scale),
                                  alpha: alpha, shows: layer.shows)
            }
            renderer = try SceneRenderer(device: device, layers: layers, particleCount: scene.particles)
            self.loader = loader
        } catch {
            Logger(subsystem: "com.invaliderrors.ikigai", category: "scene").error("Scene not loaded: \(error)")
            return nil
        }
        textureKey = Self.textureKey(scene)
        masks = scene.layers.map(\.mask)
        ripples = scene.pointer.ripples
        renderer.pointerLight = Float(scene.pointer.light)
        renderer.night = Self.night(scene)
        renderer.music = Float(scene.music)
        renderer.particleStyle = Self.styleIndex(scene.particleStyle)
        renderer.attach(to: metalView)
        metalView.isPaused = true
    }

    isolated deinit {
        if listening { MusicListener.shared.end() }
    }

    public func setPlaying(_ playing: Bool) {
        metalView.isPaused = !playing
        self.playing = playing
        updateListening()
    }

    /// Listens to the music only while playing a scene that follows it: a paused scene costs nothing.
    private func updateListening() {
        let wanted = playing && renderer.music > 0
        guard wanted != listening else { return }
        listening = wanted
        wanted ? MusicListener.shared.begin() : MusicListener.shared.end()
    }

    /// Ripples the picture where it was clicked, if the scene asks for that and Reduce Motion is off.
    public func pointerDown(at point: CGPoint) {
        guard ripples, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        renderer.ripple(at: point)
    }

    /// Shows the scene at a fixed daylight level (1 day, 0 night) instead of the clock's; nil follows the clock.
    public func previewDaylight(_ daylight: Double?) {
        renderer.daylightOverride = daylight
    }

    /// The part of a layer's picture with visible pixels (0...1, origin top-left), as measured at load; nil while
    /// the layer isn't loaded yet.
    public func visibleBounds(ofLayer index: Int) -> CGRect? {
        renderer.layers.indices.contains(index) ? renderer.layers[index].bounds : nil
    }

    /// Whether a layer has visible pixels at a point of its picture (0...1, origin top-left), for picking it.
    public func layer(_ index: Int, isVisibleAt point: CGPoint) -> Bool {
        renderer.layers.indices.contains(index) && renderer.layers[index].alpha?.isVisible(at: point) == true
    }

    /// Shows one layer with another effect until the next `applyLive`, for trying effects before choosing one.
    public func tryEffect(_ effect: SceneDocument.Effect, onLayer index: Int) {
        guard renderer.layers.indices.contains(index) else { return }
        renderer.layers[index].effect = SceneLayer.Effect(effect)
    }

    /// Applies an edited scene without reloading: depth, effect, glow strength, placement, particles, the
    /// pointer effects, time of day and music change in place.
    /// A changed mask is loaded in place. Returns false when the edit needs other new textures (images, blur,
    /// grade, glow turned on or off, scroll's full-width bounds); the caller then builds a new host.
    public func applyLive(_ scene: SceneDocument.Resolved) -> Bool {
        guard Self.textureKey(scene) == textureKey else { return false }
        for (index, layer) in scene.layers.enumerated() where layer.mask != masks[index] {
            guard let texture = try? layer.mask.map({ try loader.newTexture(cgImage: try Self.cgImage(at: $0), options: [.SRGB: false]) })
            else { return false }
            renderer.layers[index].mask = texture
            masks[index] = layer.mask
        }
        for (index, layer) in scene.layers.enumerated() {
            renderer.layers[index].depth = Float(layer.depth)
            renderer.layers[index].effect = SceneLayer.Effect(layer.effect)
            renderer.layers[index].glow = Float(layer.glow)
            renderer.layers[index].offset = SIMD2(Float(layer.x), Float(layer.y))
            renderer.layers[index].scale = Float(layer.scale)
            renderer.layers[index].shows = layer.shows
        }
        renderer.night = Self.night(scene)
        renderer.music = Float(scene.music)
        updateListening()
        renderer.particleCount = scene.particles
        renderer.particleStyle = Self.styleIndex(scene.particleStyle)
        renderer.pointerLight = Float(scene.pointer.light)
        ripples = scene.pointer.ripples
        return true
    }

    private static func textureKey(_ scene: SceneDocument.Resolved) -> [String] {
        let g = scene.grade
        return ["\(g.brightness) \(g.contrast) \(g.saturation)"] + scene.layers.map {
            "\($0.image.path)|\($0.blur)|\($0.glow > 0)|\($0.effect == .scroll)"
        }
    }

    private static func night(_ scene: SceneDocument.Resolved) -> SIMD2<Float> {
        SIMD2(Float(scene.night.brightness), Float(scene.night.saturation))
    }

    private static func styleIndex(_ style: SceneDocument.ParticleStyle) -> Int32 {
        Int32(SceneDocument.ParticleStyle.allCases.firstIndex(of: style) ?? 0)
    }

    nonisolated static func cgImage(at url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw CocoaError(.fileReadCorruptFile) }
        return image
    }
}

extension SceneLayer.Effect {
    init(_ effect: SceneDocument.Effect) {
        switch effect {
        case .none: self = .none
        case .sway: self = .sway
        case .ripple: self = .ripple
        case .wave: self = .wave
        case .shake: self = .shake
        case .scroll: self = .scroll
        }
    }
}
