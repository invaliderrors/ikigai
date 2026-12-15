import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import IkigaiRender

struct MaskCanvasTests {
    @Test func paintsWhereTheBrushGoesAndErasesBack() throws {
        let canvas = try #require(MaskCanvas(width: 200, height: 100))
        let topLeft = CGPoint(x: 0.25, y: 0.25)
        #expect(canvas.level(at: topLeft) == 0)  // a new mask starts with no motion
        canvas.dab(at: topLeft, radius: 0.05, erase: false)
        #expect(canvas.level(at: topLeft) == 255)
        #expect(canvas.level(at: CGPoint(x: 0.25, y: 0.75)) == 0)  // top-left stays top-left (CoreGraphics' y runs up)
        canvas.dab(at: topLeft, radius: 0.05, erase: true)
        #expect(canvas.level(at: topLeft) == 0)
    }

    @Test func aFastStrokeLeavesNoGaps() throws {
        let canvas = try #require(MaskCanvas(width: 400, height: 200))
        canvas.stroke(from: CGPoint(x: 0.1, y: 0.5), to: CGPoint(x: 0.9, y: 0.5), radius: 0.02, erase: false)
        for x in stride(from: 0.12, through: 0.88, by: 0.01) {
            #expect(canvas.level(at: CGPoint(x: x, y: 0.5)) > 200, "gap at \(x)")
        }
        #expect(canvas.level(at: CGPoint(x: 0.5, y: 0.2)) == 0)
    }

    @Test func anExistingMaskIsTheStartingPoint() throws {
        let white = try #require(MaskCanvas(width: 8, height: 8))
        white.dab(at: CGPoint(x: 0.5, y: 0.5), radius: 2, erase: false)
        let copy = try #require(MaskCanvas(width: 64, height: 32, from: white.image))
        #expect(copy.level(at: CGPoint(x: 0.5, y: 0.5)) > 200)
        let file = FileManager.default.temporaryDirectory.appending(path: "mask-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        try copy.writePNG(to: file)
        let read = try #require(CGImageSourceCreateWithURL(file as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        #expect(read.width == 64 && read.height == 32)
    }
}
