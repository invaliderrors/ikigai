// Generates the Studio's scene templates: layered scenes whose layer names say what each one is for, made to
// have their pictures replaced. Each template is a folder with PNG layers and scene.json (format version 5).
// Usage: swift scripts/make-templates.swift App/Resources/Templates
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let root = URL(fileURLWithPath: CommandLine.arguments[1])
let W = 1920, H = 1200
var folder = root

func png(_ name: String, gray: Bool = false, _ draw: (CGContext) -> Void) {
    let context = gray
        ? CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        : CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    draw(context)
    let destination = CGImageDestinationCreateWithURL(folder.appending(path: name) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(destination), "couldn't write \(name)")
}

func template(_ name: String, scene: String, _ layers: () -> Void) throws {
    folder = root.appending(path: name)
    try? FileManager.default.removeItem(at: folder)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    layers()
    try Data(scene.utf8).write(to: folder.appending(path: "scene.json"))
    print("Wrote \(name)")
}

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// A vertical gradient from the bottom colour to the top one (CoreGraphics' y runs up).
func gradient(_ c: CGContext, _ colours: [UInt32], from: CGFloat = 0, to: CGFloat = CGFloat(H)) {
    let locations = colours.indices.map { CGFloat($0) / CGFloat(max(colours.count - 1, 1)) }
    c.drawLinearGradient(CGGradient(colorsSpace: nil, colors: colours.map { color($0) } as CFArray, locations: locations)!,
                         start: CGPoint(x: 0, y: from), end: CGPoint(x: 0, y: to), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

/// Rolling hills: a filled ridge line.
func ridge(_ c: CGContext, base: CGFloat, amplitude: CGFloat, frequency: CGFloat, phase: CGFloat = 0, fill: CGColor) {
    c.move(to: .zero)
    for x in stride(from: 0, through: W, by: 6) {
        let u = CGFloat(x) / CGFloat(W)
        c.addLine(to: CGPoint(x: CGFloat(x), y: base + amplitude * (0.5 + 0.5 * sin(u * frequency + phase)) + amplitude * 0.12 * sin(u * 37 + phase)))
    }
    c.addLine(to: CGPoint(x: W, y: 0)); c.closePath(); c.setFillColor(fill); c.fillPath()
}

/// A repeatable random sequence, so the templates come out the same every time.
struct Random {
    var seed: UInt64
    mutating func next() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(seed >> 33) / CGFloat(1 << 31) }
}

func grass(_ c: CGContext, fill: CGColor) {
    var r = Random(seed: 7)
    c.setFillColor(fill)
    c.fill(CGRect(x: 0, y: 0, width: W, height: 120))
    for _ in 0..<900 {
        let x = r.next() * CGFloat(W), height = 60 + r.next() * 170, lean = (r.next() - 0.5) * 50
        c.move(to: CGPoint(x: x - 7, y: 100)); c.addQuadCurve(to: CGPoint(x: x + lean, y: 100 + height), control: CGPoint(x: x, y: 100 + height * 0.6))
        c.addQuadCurve(to: CGPoint(x: x + 7, y: 100), control: CGPoint(x: x + 3, y: 100 + height * 0.5)); c.closePath()
    }
    c.fillPath()
}

func buildings(_ c: CGContext, seed: UInt64, base: CGFloat, tallest: CGFloat, width: ClosedRange<CGFloat>, fill: CGColor, windows: CGColor?, lit: CGFloat) {
    var r = Random(seed: seed)
    var x: CGFloat = -20
    while x < CGFloat(W) {
        let w = width.lowerBound + r.next() * (width.upperBound - width.lowerBound), h = tallest * (0.35 + 0.65 * r.next())
        c.setFillColor(fill); c.fill(CGRect(x: x, y: 0, width: w, height: base + h))
        if let windows {
            c.setFillColor(windows)
            for wy in stride(from: base + 30, to: base + h - 20, by: 28) {
                for wx in stride(from: x + 10, to: x + w - 16, by: 22) where r.next() < lit { c.fill(CGRect(x: wx, y: wy, width: 9, height: 13)) }
            }
        }
        x += w + 4 + r.next() * 18
    }
}

try template("Parallax Landscape", scene: """
{
  "version": 5,
  "pointer": { "light": 0.35 },
  "particles": 400,
  "particleStyle": "dust",
  "night": { "brightness": 0.45, "saturation": 0.6 },
  "layers": [
    { "image": "sky.png", "shows": "day" },
    { "image": "night-sky.png", "shows": "night" },
    { "image": "far-hills.png", "depth": 0.1, "blur": 0.3 },
    { "image": "middle-hills.png", "depth": 0.35 },
    { "image": "foreground.png", "depth": 0.8, "effect": "sway", "mask": "foreground-mask.png" }
  ]
}
""") {
    png("sky.png") { gradient($0, [0xF6D3A8, 0xA9C9E4, 0x5D8FC6], from: 500) }
    // After dusk the day sky fades out and this one fades in; the hills dim to the scene's night mood.
    png("night-sky.png") { c in
        gradient(c, [0x2A3560, 0x121A3C, 0x070A1C], from: 500)
        var r = Random(seed: 33)
        for _ in 0..<500 {
            let size = 1.5 + r.next() * r.next() * 4
            c.setFillColor(color(0xFFF6E0, 0.3 + 0.7 * r.next()))
            c.fillEllipse(in: CGRect(x: r.next() * CGFloat(W), y: 520 + r.next() * CGFloat(H - 520), width: size, height: size))
        }
    }
    png("far-hills.png") { ridge($0, base: 480, amplitude: 180, frequency: 5, fill: color(0x7FA7A8)) }
    png("middle-hills.png") { ridge($0, base: 260, amplitude: 160, frequency: 3, phase: 1.3, fill: color(0x4E7F67)) }
    png("foreground.png") { grass($0, fill: color(0x27452F)) }
    png("foreground-mask.png", gray: true) { c in
        // The blades sway, the ground they grow from doesn't.
        c.setFillColor(gray: 0, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: W, height: H))
        c.drawLinearGradient(CGGradient(colorSpace: CGColorSpaceCreateDeviceGray(), colorComponents: [0, 1, 1, 1], locations: [0, 1], count: 2)!,
                             start: CGPoint(x: 0, y: 110), end: CGPoint(x: 0, y: 260), options: [.drawsAfterEndLocation])
    }
}

try template("Rainy Night", scene: """
{
  "version": 5,
  "pointer": { "light": 0.5, "ripples": true },
  "particles": 1600,
  "particleStyle": "rain",
  "grade": { "brightness": 0.95, "contrast": 1.05, "saturation": 0.9 },
  "layers": [
    { "image": "sky.png" },
    { "image": "far-skyline.png", "depth": 0.12, "blur": 0.25 },
    { "image": "near-skyline.png", "depth": 0.45, "glow": 0.45 }
  ]
}
""") {
    png("sky.png") { gradient($0, [0x3A2E4F, 0x161A33, 0x0A0C1A], from: 200) }
    png("far-skyline.png") { buildings($0, seed: 3, base: 160, tallest: 520, width: 50...120, fill: color(0x252642), windows: color(0x8E7A5A), lit: 0.18) }
    png("near-skyline.png") { buildings($0, seed: 11, base: 0, tallest: 560, width: 120...260, fill: color(0x0E0F1C), windows: color(0xF2C27A), lit: 0.3) }
}

try template("Starry Night", scene: """
{
  "version": 5,
  "pointer": { "light": 0.6 },
  "particles": 150,
  "particleStyle": "dust",
  "layers": [
    { "image": "sky.png" },
    { "image": "stars.png", "effect": "scroll", "mask": "stars-speed.png" },
    { "image": "moon.png", "depth": 0.05, "glow": 0.6 },
    { "image": "ridge.png", "depth": 0.5 }
  ]
}
""") {
    png("sky.png") { gradient($0, [0x2B3D6B, 0x111A3A, 0x05060F], from: 150) }
    png("stars.png") { c in
        var r = Random(seed: 21)
        for _ in 0..<700 {
            let size = 1.5 + r.next() * r.next() * 5
            c.setFillColor(color(0xFFF6E0, 0.35 + 0.65 * r.next()))
            c.fillEllipse(in: CGRect(x: r.next() * CGFloat(W), y: 260 + r.next() * CGFloat(H - 260), width: size, height: size))
        }
    }
    // Scroll speed: stars higher up drift faster.
    png("stars-speed.png", gray: true) { c in
        c.drawLinearGradient(CGGradient(colorSpace: CGColorSpaceCreateDeviceGray(), colorComponents: [0.1, 1, 0.8, 1], locations: [0, 1], count: 2)!,
                             start: .zero, end: CGPoint(x: 0, y: H), options: [])
    }
    png("moon.png") { c in c.setFillColor(color(0xF4EBD0)); c.fillEllipse(in: CGRect(x: 1320, y: 780, width: 170, height: 170)) }
    png("ridge.png") { ridge($0, base: 120, amplitude: 220, frequency: 4.2, phase: 0.6, fill: color(0x04050B)) }
}
