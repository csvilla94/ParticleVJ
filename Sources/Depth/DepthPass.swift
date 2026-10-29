import Metal

/// What the render loop asks of the depth pass this frame.
struct DepthFrameRequest {
    /// Newest model result for the current source, if any yet.
    var map: DepthMap?
    /// The model's input texture, when this frame captures a new input for it.
    var capture: MTLTexture?
    /// How far the smoothed map moves toward `map` this frame (1 = jump).
    var blend: Float
}

/// GPU side of AI depth: writes the model's input from the source, and keeps a smoothed,
/// normalized depth map (0 far .. 1 near, model resolution) that the particles sample.
/// Both run in one small compute pass.
final class DepthPass {
    private let inputPipeline: MTLComputePipelineState
    private let smoothPipeline: MTLComputePipelineState
    /// Ping-pong pair: each frame reads one and writes the other.
    private let smoothed: [MTLTexture]
    private var current = 0

    init(device: MTLDevice, library: MTLLibrary) throws {
        func kernel(_ name: String) throws -> MTLComputePipelineState {
            guard let fn = library.makeFunction(name: name) else { throw GPUError.creationFailed("kernel \(name)") }
            return try device.makeComputePipelineState(function: fn)
        }
        inputPipeline = try kernel("depthInput")
        smoothPipeline = try kernel("depthSmooth")
        smoothed = try (0..<2).map { i in
            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .r16Float, width: DepthEstimator.inputWidth, height: DepthEstimator.inputHeight,
                mipmapped: false)
            desc.usage = [.shaderRead, .shaderWrite]
            desc.storageMode = .private
            guard let t = device.makeTexture(descriptor: desc) else { throw GPUError.creationFailed("depth map") }
            t.label = "Depth map (smoothed) \(i)"
            return t
        }
    }

    /// Encodes the capture and/or smoothing for this frame. Returns the depth map for the
    /// particles, or nil when there's no model result yet (particles use brightness).
    /// `source` is the raw (sRGB-encoded) mipmapped source texture.
    func encode(into commandBuffer: MTLCommandBuffer, slot: Int, request: DepthFrameRequest,
                source: MTLTexture, homeRect: HomeRect, perf: PerfMonitor) -> MTLTexture? {
        guard request.capture != nil || request.map != nil else { return nil }
        let pass = MTLComputePassDescriptor()
        perf.attach(.depth, slot: slot, to: pass)
        guard let enc = commandBuffer.makeComputeCommandEncoder(descriptor: pass) else { return nil }
        enc.label = "AI depth"

        var u = DepthUniforms()
        u.homeRect = homeRect.simd
        if let capture = request.capture {
            // Mip level that averages about one model-input pixel of the source.
            let texelsPerInput = Float(source.width) * homeRect.width / Float(capture.width)
            u.sourceLod = max(0, log2(max(texelsPerInput, 1)))
            enc.setComputePipelineState(inputPipeline)
            enc.setTexture(source, index: Int(TextureIndexSource.rawValue))
            enc.setTexture(capture, index: Int(TextureIndexDepthOut.rawValue))
            enc.setBytes(&u, length: MemoryLayout<DepthUniforms>.stride, index: 0)
            enc.dispatchThreads(MTLSize(width: capture.width, height: capture.height, depth: 1),
                                threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        }

        var result: MTLTexture?
        if let map = request.map {
            u.depthLow = map.low
            u.depthHigh = map.high
            u.blend = min(max(request.blend, 0), 1)
            let previous = smoothed[current]
            current ^= 1
            let next = smoothed[current]
            enc.setComputePipelineState(smoothPipeline)
            enc.setTexture(map.texture, index: Int(TextureIndexDepth.rawValue))
            enc.setTexture(previous, index: Int(TextureIndexDepthPrevious.rawValue))
            enc.setTexture(next, index: Int(TextureIndexDepthOut.rawValue))
            enc.setBytes(&u, length: MemoryLayout<DepthUniforms>.stride, index: 0)
            enc.dispatchThreads(MTLSize(width: next.width, height: next.height, depth: 1),
                                threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            result = next
        }
        enc.endEncoding()
        return result
    }
}
