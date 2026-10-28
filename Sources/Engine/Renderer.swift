import Metal
import QuartzCore

/// Encodes one frame: produce the output texture once, then let the preview and
/// Syphon consume it. Nothing is rendered twice.
final class Renderer {
    static let outputPixelFormat: MTLPixelFormat = .bgra8Unorm

    let gpu: GPUContext
    let outputTexture: MTLTexture
    private let signalPipeline: MTLRenderPipelineState
    private let previewPipeline: MTLRenderPipelineState
    private let uniformBuffers: [MTLBuffer]

    init(gpu: GPUContext, outputWidth: Int, outputHeight: Int, framesInFlight: Int) throws {
        self.gpu = gpu
        let device = gpu.device

        let texDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: Self.outputPixelFormat, width: outputWidth, height: outputHeight, mipmapped: false)
        texDesc.usage = [.renderTarget, .shaderRead]
        texDesc.storageMode = .private
        guard let tex = device.makeTexture(descriptor: texDesc) else { throw GPUError.creationFailed("output texture") }
        tex.label = "Output \(outputWidth)x\(outputHeight)"
        outputTexture = tex

        signalPipeline = try Self.makePipeline(device: device, library: gpu.library, label: "TestSignal",
                                               vertex: "fullscreenVertex", fragment: "testSignalFragment")
        previewPipeline = try Self.makePipeline(device: device, library: gpu.library, label: "Preview",
                                                vertex: "previewVertex", fragment: "previewFragment")

        uniformBuffers = try (0..<framesInFlight).map { i in
            guard let b = device.makeBuffer(length: MemoryLayout<FrameUniforms>.stride, options: .storageModeShared) else {
                throw GPUError.creationFailed("uniform buffer")
            }
            b.label = "FrameUniforms[\(i)]"
            return b
        }
    }

    private static func makePipeline(device: MTLDevice, library: MTLLibrary, label: String,
                                     vertex: String, fragment: String) throws -> MTLRenderPipelineState {
        let desc = MTLRenderPipelineDescriptor()
        desc.label = label
        desc.vertexFunction = library.makeFunction(name: vertex)
        desc.fragmentFunction = library.makeFunction(name: fragment)
        guard desc.vertexFunction != nil, desc.fragmentFunction != nil else {
            throw GPUError.creationFailed("shader functions \(vertex)/\(fragment)")
        }
        desc.colorAttachments[0].pixelFormat = outputPixelFormat
        return try device.makeRenderPipelineState(descriptor: desc)
    }

    /// The only per-frame CPU→GPU write: the uniform snapshot for this slot.
    func encodeOutput(into commandBuffer: MTLCommandBuffer, slot: Int, uniforms: FrameUniforms, perf: PerfMonitor) {
        var u = uniforms
        memcpy(uniformBuffers[slot].contents(), &u, MemoryLayout<FrameUniforms>.stride)

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = outputTexture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        perf.attach(.testSignal, slot: slot, to: pass)

        guard let enc = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        enc.label = "TestSignal"
        enc.setRenderPipelineState(signalPipeline)
        enc.setFragmentBuffer(uniformBuffers[slot], offset: 0, index: Int(BufferIndexFrameUniforms.rawValue))
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
    }

    /// Draws the finished output texture into the preview drawable, aspect-fit.
    func encodePreview(into commandBuffer: MTLCommandBuffer, drawable: CAMetalDrawable, slot: Int, perf: PerfMonitor) {
        let target = drawable.texture
        let outAspect = Float(outputTexture.width) / Float(outputTexture.height)
        let viewAspect = Float(target.width) / Float(max(target.height, 1))
        var p = PreviewUniforms()
        p.scale = viewAspect > outAspect
            ? SIMD2<Float>(outAspect / viewAspect, 1)
            : SIMD2<Float>(1, viewAspect / outAspect)

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        perf.attach(.preview, slot: slot, to: pass)

        guard let enc = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        enc.label = "Preview"
        enc.setRenderPipelineState(previewPipeline)
        enc.setVertexBytes(&p, length: MemoryLayout<PreviewUniforms>.stride, index: Int(BufferIndexPreviewUniforms.rawValue))
        enc.setFragmentTexture(outputTexture, index: Int(TextureIndexSource.rawValue))
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
    }
}
