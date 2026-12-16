import Metal
import Testing
@testable import IkigaiRender

@MainActor struct SceneRendererTests {
    /// The shaders compile from source at startup, so a mistake in them only shows when a scene loads.
    @Test func shadersCompile() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }  // no GPU on this machine
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 4, height: 4, mipmapped: false)
        let texture = try #require(device.makeTexture(descriptor: descriptor))
        let renderer = try SceneRenderer(device: device, layers: [SceneLayer(texture: texture, depth: 0.5)], particleCount: 10)
        renderer.ripple(at: CGPoint(x: 0.5, y: 0.5))
        #expect(renderer.layers.count == 1)
    }
}
