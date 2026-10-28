import AppKit
import Metal

/// Publishes the output texture to Syphon clients (Resolume) on the frame's own
/// command buffer. Same-format, unflipped textures take Syphon's fast blit path.
final class SyphonOutput {
    let name: String
    private let server: SyphonMetalServer

    init(name: String, device: MTLDevice) {
        self.name = name
        server = SyphonMetalServer(name: name, device: device, options: nil)
    }

    var hasClients: Bool { server.hasClients }

    /// Metal textures are top-left origin, which is what Syphon expects with `flipped: false`.
    func publish(_ texture: MTLTexture, on commandBuffer: MTLCommandBuffer) {
        guard server.hasClients else { return }
        let region = NSRect(x: 0, y: 0, width: texture.width, height: texture.height)
        server.publishFrameTexture(texture, on: commandBuffer, imageRegion: region, flipped: false)
    }

    func stop() { server.stop() }
}
