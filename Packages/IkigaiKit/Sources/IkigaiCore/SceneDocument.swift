import CoreGraphics
import Foundation

/// A scene wallpaper's `scene.json`: image layers back to front, each with depth, an optional masked
/// effect, blur and glow, plus a colour grade and particles. Paths are relative to the scene file's
/// folder and must stay inside the package. Versioned on its own, so the manifest format doesn't
/// change when scenes grow.
///
/// Version 2 added wave, shake and scroll, per-layer blur and glow, the grade, and particle styles.
/// Version 3 added each layer's position and size. Version 4 added the pointer's light and click ripples.
/// Older files read unchanged.
public struct SceneDocument: Codable, Hashable, Sendable {
    public static let currentVersion = 4
    public static let scaleRange = 0.1...4.0
    public static let maxLayers = 32
    public static let maxParticles = 5000

    public enum Effect: String, Codable, Sendable, CaseIterable {
        case none, sway, ripple, wave, shake, scroll

        /// The name people see.
        public var title: String { self == .none ? "Still" : rawValue.capitalized }

        /// What it looks like and what it suits, in one line.
        public var summary: String {
            switch self {
            case .none: "No motion of its own; it still moves with the pointer."
            case .sway: "Bends gently, more toward the top: trees, grass, hanging lights."
            case .ripple: "Small shimmering waves: water, reflections."
            case .wave: "A slow swell travelling sideways: cloth, flags, tall grass."
            case .shake: "A fine trembling: heat haze, fire, distant air."
            case .scroll: "Drifts sideways and wraps around: clouds, fog, stars."
            }
        }
    }

    public enum ParticleStyle: String, Codable, Sendable, CaseIterable {
        case snow, rain, dust, petals, embers
    }

    public struct Layer: Codable, Hashable, Sendable {
        public var image: String
        /// 0 stays still; 1 moves most with the mouse.
        public var depth: Double
        public var effect: Effect
        /// Greyscale image; white is full effect, black none.
        public var mask: String?
        /// 0...1, applied once when the scene loads (depth of field costs nothing per frame).
        public var blur: Double
        /// 0...1, a soft pulsing bloom drawn over the layer.
        public var glow: Double
        /// Where the picture sits, in fractions of the screen (0.1 is a tenth of its width or height; y runs down).
        public var x: Double
        public var y: Double
        /// Size around the screen's centre; 1 fills the screen as the picture was made.
        public var scale: Double

        public init(image: String, depth: Double = 0, effect: Effect = .none, mask: String? = nil, blur: Double = 0, glow: Double = 0,
                    x: Double = 0, y: Double = 0, scale: Double = 1) {
            self.image = image
            self.depth = depth
            self.effect = effect
            self.mask = mask
            self.blur = blur
            self.glow = glow
            self.x = x
            self.y = y
            self.scale = scale
        }

        /// How much bigger than the screen a layer is drawn so parallax never shows its edge.
        public static func overscan(depth: Double) -> Double { 1 + 0.03 * depth }

        /// Where part of the picture (in 0...1 picture coordinates, origin top-left) lands on screen, in the same
        /// coordinates, before parallax. The renderer draws with the same placement.
        public static func placed(_ rect: CGRect, x: Double, y: Double, scale: Double, depth: Double) -> CGRect {
            let s = CGFloat(scale * overscan(depth: depth))
            let minX: CGFloat = 0.5 + (rect.minX - 0.5) * s + CGFloat(x)
            let minY: CGFloat = 0.5 + (rect.minY - 0.5) * s + CGFloat(y)
            return CGRect(x: minX, y: minY, width: rect.width * s, height: rect.height * s)
        }

        /// The inverse of `placed` for one point: which point of the picture is at a point of the screen.
        public static func picturePoint(at point: CGPoint, x: Double, y: Double, scale: Double, depth: Double) -> CGPoint {
            let s = CGFloat(scale * overscan(depth: depth))
            return CGPoint(x: 0.5 + (point.x - 0.5 - CGFloat(x)) / s, y: 0.5 + (point.y - 0.5 - CGFloat(y)) / s)
        }

        // Everything but `image` is optional in the file, so hand-written scenes stay short.
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            image = try c.decode(String.self, forKey: .image)
            depth = try c.decodeIfPresent(Double.self, forKey: .depth) ?? 0
            effect = try c.decodeIfPresent(Effect.self, forKey: .effect) ?? .none
            mask = try c.decodeIfPresent(String.self, forKey: .mask)
            blur = try c.decodeIfPresent(Double.self, forKey: .blur) ?? 0
            glow = try c.decodeIfPresent(Double.self, forKey: .glow) ?? 0
            x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 0
            y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 0
            scale = try c.decodeIfPresent(Double.self, forKey: .scale) ?? 1
        }
    }

    /// A whole-scene colour grade. 1 leaves the picture as it is.
    public struct Grade: Codable, Hashable, Sendable {
        public var brightness: Double
        public var contrast: Double
        public var saturation: Double

        public static let neutral = Grade(brightness: 1, contrast: 1, saturation: 1)

        public init(brightness: Double = 1, contrast: Double = 1, saturation: Double = 1) {
            self.brightness = brightness
            self.contrast = contrast
            self.saturation = saturation
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            brightness = try c.decodeIfPresent(Double.self, forKey: .brightness) ?? 1
            contrast = try c.decodeIfPresent(Double.self, forKey: .contrast) ?? 1
            saturation = try c.decodeIfPresent(Double.self, forKey: .saturation) ?? 1
        }
    }

    /// How the scene answers the pointer on the desktop. Off unless a scene asks for it.
    public struct Pointer: Codable, Hashable, Sendable {
        /// 0...1, a soft light that follows the pointer.
        public var light: Double
        /// Clicking the desktop sends ripples through the picture.
        public var ripples: Bool

        public static let off = Pointer()

        public init(light: Double = 0, ripples: Bool = false) {
            self.light = light
            self.ripples = ripples
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            light = try c.decodeIfPresent(Double.self, forKey: .light) ?? 0
            ripples = try c.decodeIfPresent(Bool.self, forKey: .ripples) ?? false
        }
    }

    public var version: Int
    public var layers: [Layer]
    public var particles: Int
    public var particleStyle: ParticleStyle
    public var grade: Grade
    public var pointer: Pointer

    public init(layers: [Layer], particles: Int = 0, particleStyle: ParticleStyle = .snow, grade: Grade = .neutral,
                pointer: Pointer = .off) {
        self.version = Self.currentVersion
        self.layers = layers
        self.particles = particles
        self.particleStyle = particleStyle
        self.grade = grade
        self.pointer = pointer
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        layers = try c.decode([Layer].self, forKey: .layers)
        particles = try c.decodeIfPresent(Int.self, forKey: .particles) ?? 0
        particleStyle = try c.decodeIfPresent(ParticleStyle.self, forKey: .particleStyle) ?? .snow
        grade = try c.decodeIfPresent(Grade.self, forKey: .grade) ?? .neutral
        pointer = try c.decodeIfPresent(Pointer.self, forKey: .pointer) ?? .off
    }

    public enum Failure: Error, Equatable {
        case unreadable
        case newerVersion(found: Int, supported: Int)
        case noLayers
        case tooManyLayers(Int)
        case missingFile(String)
    }

    /// A scene whose file references are resolved and whose values are clamped to safe ranges.
    public struct Resolved: Sendable {
        public struct Layer: Sendable {
            public var image: URL
            public var mask: URL?
            public var depth: Double
            public var effect: Effect
            public var blur: Double
            public var glow: Double
            public var x: Double
            public var y: Double
            public var scale: Double
        }
        public var layers: [Layer]
        public var particles: Int
        public var particleStyle: ParticleStyle
        public var grade: Grade
        public var pointer: Pointer
    }

    /// Reads and validates a scene. It may come from a stranger: every referenced file must exist inside
    /// the package, every number is clamped to a sane range, and a newer version is refused.
    public static func load(entry: URL, package: URL) throws -> Resolved {
        guard let data = try? Data(contentsOf: entry) else { throw Failure.unreadable }
        // Check the version before decoding the rest: a newer file may use effects this build doesn't know.
        struct Header: Decodable { var version: Int }
        guard let header = try? JSONDecoder().decode(Header.self, from: data) else { throw Failure.unreadable }
        guard header.version <= currentVersion else { throw Failure.newerVersion(found: header.version, supported: currentVersion) }
        guard let scene = try? JSONDecoder().decode(SceneDocument.self, from: data) else { throw Failure.unreadable }
        return try resolve(scene, folder: entry.deletingLastPathComponent(), package: package)
    }

    /// Validates a scene held in memory (the Studio's working copy) with the same rules as `load`.
    /// Paths are relative to `folder`, which must be inside `package`.
    public static func resolve(_ scene: SceneDocument, folder: URL, package: URL) throws -> Resolved {
        guard !scene.layers.isEmpty else { throw Failure.noLayers }
        guard scene.layers.count <= maxLayers else { throw Failure.tooManyLayers(scene.layers.count) }
        let root = package.standardizedFileURL.path + "/"
        func file(_ path: String) throws -> URL {
            // Relative to the scene's folder, but never outside the package.
            guard let url = PackagePath.resolve(path, in: folder), url.path.hasPrefix(root),
                  FileManager.default.fileExists(atPath: url.path) else { throw Failure.missingFile(path) }
            return url
        }
        func unit(_ value: Double) -> Double { value.isFinite ? min(max(value, 0), 1) : 0 }
        func grade(_ value: Double) -> Double { value.isFinite ? min(max(value, 0), 2) : 1 }
        func offset(_ value: Double) -> Double { value.isFinite ? min(max(value, -1), 1) : 0 }
        func size(_ value: Double) -> Double { value.isFinite ? min(max(value, scaleRange.lowerBound), scaleRange.upperBound) : 1 }

        let layers = try scene.layers.map { layer in
            Resolved.Layer(image: try file(layer.image), mask: try layer.mask.map(file), depth: unit(layer.depth),
                           effect: layer.effect, blur: unit(layer.blur), glow: unit(layer.glow),
                           x: offset(layer.x), y: offset(layer.y), scale: size(layer.scale))
        }
        return Resolved(layers: layers, particles: min(max(scene.particles, 0), maxParticles), particleStyle: scene.particleStyle,
                        grade: Grade(brightness: grade(scene.grade.brightness), contrast: grade(scene.grade.contrast),
                                     saturation: grade(scene.grade.saturation)),
                        pointer: Pointer(light: unit(scene.pointer.light), ripples: scene.pointer.ripples))
    }
}
