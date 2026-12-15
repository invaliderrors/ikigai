import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A greyscale mask being painted: white where a layer's motion happens, black where it doesn't.
/// Points are in picture coordinates (0...1, origin top-left), the same space the shader samples masks in.
public struct MaskCanvas {
    public let width: Int
    public let height: Int
    private let context: CGContext

    /// A blank mask (all black: no motion until painted), or a copy of an existing one stretched to this size.
    public init?(width: Int, height: Int, from existing: CGImage? = nil) {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        self.width = width
        self.height = height
        self.context = context
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if let existing {
            context.interpolationQuality = .high
            context.draw(existing, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    /// Paints a soft round dab: solid in the middle half, fading to nothing at `radius` (a fraction of the width).
    public func dab(at point: CGPoint, radius: CGFloat, erase: Bool) {
        let r = max(radius * CGFloat(width), 1)
        // CoreGraphics' y runs up; picture coordinates run down.
        let centre = CGPoint(x: point.x * CGFloat(width), y: (1 - point.y) * CGFloat(height))
        let grey: CGFloat = erase ? 0 : 1
        guard let gradient = CGGradient(colorSpace: CGColorSpaceCreateDeviceGray(),
                                        colorComponents: [grey, 1, grey, 1, grey, 0], locations: [0, 0.5, 1], count: 3)
        else { return }
        context.drawRadialGradient(gradient, startCenter: centre, startRadius: 0, endCenter: centre, endRadius: r, options: [])
    }

    /// Dabs along a line closely enough that a fast stroke stays continuous.
    public func stroke(from start: CGPoint, to end: CGPoint, radius: CGFloat, erase: Bool) {
        // Distance in mask pixels, with y scaled to the same units as x.
        let dx = (end.x - start.x) * CGFloat(width), dy = (end.y - start.y) * CGFloat(height)
        let spacing = max(radius * CGFloat(width) * 0.25, 1)
        let steps = max(Int((hypot(dx, dy) / spacing).rounded(.up)), 1)
        for i in 1...steps {
            let t = CGFloat(i) / CGFloat(steps)
            dab(at: CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t), radius: radius, erase: erase)
        }
    }

    /// The mask as it is now; rows run top to bottom like the picture.
    public var image: CGImage? { context.makeImage() }

    /// Grey level (0...255) at a picture point, for tests.
    func level(at point: CGPoint) -> UInt8 {
        guard let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return 0 }
        let x = min(Int(point.x * CGFloat(width)), width - 1), y = min(Int(point.y * CGFloat(height)), height - 1)
        return data[y * context.bytesPerRow + x]  // memory rows run top to bottom
    }

    /// Writes the mask as a greyscale PNG.
    public func writePNG(to url: URL) throws {
        guard let image, let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }
}
