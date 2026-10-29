import CoreVideo
import Metal
import QuartzCore

/// A decoded video frame wrapped as a Metal texture without copying. The CVMetalTexture
/// must stay alive until the GPU has finished reading it.
struct VideoFrame {
    let pixelBuffer: CVPixelBuffer
    let cvTexture: CVMetalTexture
    let texture: MTLTexture
}

/// Encodes one frame: produce the output texture once, then let the preview and
/// Syphon consume it. Nothing is rendered twice.
final class Renderer {
    static let outputPixelFormat: MTLPixelFormat = .bgra8Unorm

    let gpu: GPUContext
    let outputTexture: MTLTexture
    private let sourcePipeline: MTLRenderPipelineState
    private let previewPipeline: MTLRenderPipelineState
    private let uniformBuffers: [MTLBuffer]
    private let textureCache: CVMetalTextureCache
    /// Bound when there's no video so the shader never reads an unbound slot.
    private let placeholderTexture: MTLTexture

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

        sourcePipeline = try Self.makePipeline(device: device, library: gpu.library, label: "Source",
                                               vertex: "fullscreenVertex", fragment: "sourceFragment")
        previewPipeline = try Self.makePipeline(device: device, library: gpu.library, label: "Preview",
                                                vertex: "previewVertex", fragment: "previewFragment")

        uniformBuffers = try (0..<framesInFlight).map { i in
            guard let b = device.makeBuffer(length: MemoryLayout<FrameUniforms>.stride, options: .storageModeShared) else {
                throw GPUError.creationFailed("uniform buffer")
            }
            b.label = "FrameUniforms[\(i)]"
            return b
        }

        var cache: CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(nil, nil, device, nil, &cache) == kCVReturnSuccess, let cache else {
            throw GPUError.creationFailed("video texture cache")
        }
        textureCache = cache

        let phDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
        phDesc.usage = .shaderRead
        phDesc.storageMode = .private
        guard let ph = device.makeTexture(descriptor: phDesc) else { throw GPUError.creationFailed("placeholder texture") }
        ph.label = "Video placeholder"
        placeholderTexture = ph
    }

    /// Wraps a decoded IOSurface-backed BGRA buffer as a Metal texture (zero copy).
    func makeVideoFrame(_ pixelBuffer: CVPixelBuffer) -> VideoFrame? {
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        var cvTexture: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(
            nil, textureCache, pixelBuffer, nil, .bgra8Unorm, width, height, 0, &cvTexture)
        guard status == kCVReturnSuccess, let cvTexture, let texture = CVMetalTextureGetTexture(cvTexture) else {
            return nil
        }
        return VideoFrame(pixelBuffer: pixelBuffer, cvTexture: cvTexture, texture: texture)
    }

    /// Releases cache entries no longer referenced. Call about once a second.
    func flushTextureCache() { CVMetalTextureCacheFlush(textureCache, 0) }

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
    func encodeOutput(into commandBuffer: MTLCommandBuffer, slot: Int, uniforms: FrameUniforms,
                      video: MTLTexture?, perf: PerfMonitor) {
        var u = uniforms
        memcpy(uniformBuffers[slot].contents(), &u, MemoryLayout<FrameUniforms>.stride)

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = outputTexture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        perf.attach(.source, slot: slot, to: pass)

        guard let enc = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        enc.label = "Source"
        enc.setRenderPipelineState(sourcePipeline)
        enc.setFragmentBuffer(uniformBuffers[slot], offset: 0, index: Int(BufferIndexFrameUniforms.rawValue))
        enc.setFragmentTexture(video ?? placeholderTexture, index: Int(TextureIndexVideo.rawValue))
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
