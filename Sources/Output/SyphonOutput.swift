import AppKit
import Metal

/// Publishes the output texture to Syphon clients (Resolume) on the frame's own
/// command buffer.
///
/// Orientation: Syphon's shared IOSurface follows the OpenGL convention (first row =
/// bottom of the image), which is how Resolume reads it. Metal textures store the top row
/// first, so we publish with `flipped: true` and Syphon flips while drawing into the
/// surface. Publishing unflipped took Syphon's fast row-for-row blit and Resolume showed
/// the image upside down (found in M1.4; a Metal-style client reads it "correctly", which
/// is why the M1.1 check missed it).
final class SyphonOutput {
    let name: String
    private let server: SyphonMetalServer

    init(name: String, device: MTLDevice) {
        self.name = name
        server = SyphonMetalServer(name: name, device: device, options: nil)
    }

    var hasClients: Bool { server.hasClients }

    func publish(_ texture: MTLTexture, on commandBuffer: MTLCommandBuffer) {
        guard server.hasClients else { return }
        let region = NSRect(x: 0, y: 0, width: texture.width, height: texture.height)
        server.publishFrameTexture(texture, on: commandBuffer, imageRegion: region, flipped: true)
    }

    func stop() { server.stop() }
}
