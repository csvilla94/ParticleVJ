import Metal

/// Feedback trails (M3.2): each frame, the particle light now or the previous trail blurred
/// and faded, whichever is brighter, into one of two ping-pong textures that the tonemap
/// blends in. Full or half output resolution. Skipped entirely when Trails is 0; the history
/// starts over when trails come back on, on a new clip, or on a resize.
final class TrailsPass {
    private let pipeline: MTLComputePipelineState
    private let device: MTLDevice
    private let gpuPass: GPUPass
    private let label: String
    private var textures: [MTLTexture] = []
    /// Which of `textures` holds the latest trail.
    private var latest = 0
    private var valid = false

    /// `kernel: "edgeTrailsUpdate"` makes the Edge trails pass (owner request, 2026-11-12).
    init(device: MTLDevice, library: MTLLibrary, kernel: String = "trailsUpdate", pass: GPUPass = .trails,
         label: String = "Trails") throws {
        self.device = device
        guard let fn = library.makeFunction(name: kernel) else { throw GPUError.creationFailed("kernel \(kernel)") }
        pipeline = try device.makeComputePipelineState(function: fn)
        gpuPass = pass
        self.label = label
    }

    /// Forget the history (new clip). Render thread only.
    func reset() { valid = false }

    /// Updates the trail from this frame's HDR light and returns the texture the tonemap reads.
    /// Nil (and the history dropped) when it couldn't allocate.
    func encode(into commandBuffer: MTLCommandBuffer, slot: Int, hdr: MTLTexture, uniforms: MTLBuffer,
                decay: Float, blur: Float, halfRes: Bool, dt: Float, perf: PerfMonitor) -> MTLTexture? {
        let divisor = halfRes ? 2 : 1
        let width = max(1, hdr.width / divisor), height = max(1, hdr.height / divisor)
        if textures.first.map({ $0.width != width || $0.height != height }) ?? true {
            // Allocated on first use and when the size changes (rare: resolution or Half
            // resolution switched), so trails cost no memory until they're used.
            textures = (0..<2).compactMap { i in
                let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width,
                                                                    height: height, mipmapped: false)
                desc.usage = [.shaderRead, .shaderWrite]
                desc.storageMode = .private
                let t = device.makeTexture(descriptor: desc)
                t?.label = "\(label) \(i) \(width)x\(height)"
                return t
            }
            valid = false
            guard textures.count == 2 else { textures = []; return nil }
        }

        let pass = MTLComputePassDescriptor()
        perf.attach(gpuPass, slot: slot, to: pass)
        guard let enc = commandBuffer.makeComputeCommandEncoder(descriptor: pass) else { return nil }
        enc.label = label
        let previous = textures[latest], next = textures[1 - latest]
        // Decay is per 60 fps frame; scaled by dt, trails last as long at any frame rate.
        var t = TrailUniforms(decay: pow(min(max(decay, 0), 1), dt * 60),
                              blur: blur / Float(divisor), reset: valid ? 0 : 1, _pad: 0)
        enc.setComputePipelineState(pipeline)
        enc.setTexture(hdr, index: Int(TextureIndexSource.rawValue))
        enc.setTexture(previous, index: Int(TextureIndexTrailPrevious.rawValue))
        enc.setTexture(next, index: Int(TextureIndexTrail.rawValue))
        enc.setBuffer(uniforms, offset: 0, index: Int(BufferIndexParticleUniforms.rawValue))
        enc.setBytes(&t, length: MemoryLayout<TrailUniforms>.stride, index: 0)
        enc.dispatchThreads(MTLSize(width: width, height: height, depth: 1),
                            threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        enc.endEncoding()
        latest = 1 - latest
        valid = true
        return next
    }

    /// Trails are off this frame: the next frame they run starts a fresh history.
    func skip() { valid = false }
}
