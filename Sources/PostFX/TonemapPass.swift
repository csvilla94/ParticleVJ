import Metal

/// Linear HDR particle light → the sRGB-encoded bgra8Unorm output texture.
final class TonemapPass {
    private let pipeline: MTLRenderPipelineState

    init(device: MTLDevice, library: MTLLibrary, outputFormat: MTLPixelFormat) throws {
        let desc = MTLRenderPipelineDescriptor()
        desc.label = "Tonemap"
        desc.vertexFunction = library.makeFunction(name: "fullscreenVertex")
        desc.fragmentFunction = library.makeFunction(name: "tonemapFragment")
        guard desc.vertexFunction != nil, desc.fragmentFunction != nil else {
            throw GPUError.creationFailed("tonemap functions")
        }
        desc.colorAttachments[0].pixelFormat = outputFormat
        pipeline = try device.makeRenderPipelineState(descriptor: desc)
    }

    /// `trails`, `tilt` and `maskNoise` are only read when their effect is on; any texture can stand in otherwise.
    func encode(into commandBuffer: MTLCommandBuffer, slot: Int, hdr: MTLTexture, bloom: MTLTexture,
                trails: MTLTexture, image: MTLTexture, tilt: MTLTexture, maskNoise: MTLTexture,
                edgeTrail: MTLTexture, output: MTLTexture, uniforms: MTLBuffer, perf: PerfMonitor) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = output
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        perf.attach(.tonemap, slot: slot, to: pass)
        guard let enc = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        enc.label = "Tonemap"
        enc.setRenderPipelineState(pipeline)
        enc.setFragmentBuffer(uniforms, offset: 0, index: Int(BufferIndexParticleUniforms.rawValue))
        enc.setFragmentTexture(hdr, index: Int(TextureIndexSource.rawValue))
        enc.setFragmentTexture(bloom, index: Int(TextureIndexBloom.rawValue))
        enc.setFragmentTexture(trails, index: Int(TextureIndexTrail.rawValue))
        enc.setFragmentTexture(image, index: Int(TextureIndexMaskImage.rawValue))
        enc.setFragmentTexture(tilt, index: Int(TextureIndexTilt.rawValue))
        enc.setFragmentTexture(maskNoise, index: Int(TextureIndexMaskNoise.rawValue))
        enc.setFragmentTexture(edgeTrail, index: Int(TextureIndexEdgeTrail.rawValue))
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
    }
}
