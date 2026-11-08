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
/// Both run in one small compute pass. The person cut-out uses a second instance for
/// Vision's mask (`pass: .person`).
final class DepthPass {
    private let device: MTLDevice
    private let inputPipeline: MTLComputePipelineState
    private let smoothPipeline: MTLComputePipelineState
    private let gpuPass: GPUPass
    private let label: String
    /// Ping-pong pair at the result's size: each frame reads one and writes the other.
    private var smoothed: [MTLTexture] = []
    private var current = 0

    init(device: MTLDevice, library: MTLLibrary, pass: GPUPass = .depth, label: String = "Depth map") throws {
        func kernel(_ name: String) throws -> MTLComputePipelineState {
            guard let fn = library.makeFunction(name: name) else { throw GPUError.creationFailed("kernel \(name)") }
            return try device.makeComputePipelineState(function: fn)
        }
        self.device = device
        inputPipeline = try kernel("depthInput")
        smoothPipeline = try kernel("depthSmooth")
        gpuPass = pass
        self.label = label
    }

    /// Makes the smoothed pair match the result's size; true when they're new (nothing to ease from).
    private func fit(width: Int, height: Int) -> Bool {
        guard smoothed.first.map({ $0.width != width || $0.height != height }) ?? true else { return false }
        smoothed = (0..<2).compactMap { i in
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r16Float, width: width, height: height,
                                                                mipmapped: false)
            desc.usage = [.shaderRead, .shaderWrite]
            desc.storageMode = .private
            let t = device.makeTexture(descriptor: desc)
            t?.label = "\(label) (smoothed) \(i)"
            return t
        }
        return true
    }

    /// Encodes the capture and/or smoothing for this frame. Returns the depth map for the
    /// particles, or nil when there's no model result yet (particles use brightness).
    /// `source` is the raw (sRGB-encoded) mipmapped source texture.
    func encode(into commandBuffer: MTLCommandBuffer, slot: Int, request: DepthFrameRequest,
                source: MTLTexture, homeRect: HomeRect, perf: PerfMonitor) -> MTLTexture? {
        guard request.capture != nil || request.map != nil else { return nil }
        let pass = MTLComputePassDescriptor()
        perf.attach(gpuPass, slot: slot, to: pass)
        guard let enc = commandBuffer.makeComputeCommandEncoder(descriptor: pass) else { return nil }
        enc.label = label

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
            let fresh = fit(width: map.texture.width, height: map.texture.height)
            guard smoothed.count == 2 else { enc.endEncoding(); return nil }
            u.depthLow = map.low
            u.depthHigh = map.high
            u.blend = fresh ? 1 : min(max(request.blend, 0), 1)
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
