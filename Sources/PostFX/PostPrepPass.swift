import Metal

/// Small textures the tonemap samples for post FX (M3.3), in one timed compute pass ("Post"):
/// - tilt-shift: the particle light at quarter resolution, blurred twice (the bloom kernels
///   with no threshold); the tonemap blends toward it above and below the sharp band;
/// - image mask: the noise patches at eighth resolution (smooth, so cheap to sample).
/// Textures are allocated on first use; nothing runs when both effects are off.
final class PostPrepPass {
    private let brightPipeline: MTLComputePipelineState
    private let blurPipeline: MTLComputePipelineState
    private let maskPipeline: MTLComputePipelineState
    private let device: MTLDevice
    private var tilt: [MTLTexture] = []
    private var mask: MTLTexture?

    /// What the tonemap binds (stand-ins until first use).
    var tiltTexture: MTLTexture? { tilt.first }
    var maskTexture: MTLTexture? { mask }

    init(device: MTLDevice, library: MTLLibrary) throws {
        self.device = device
        func kernel(_ name: String) throws -> MTLComputePipelineState {
            guard let fn = library.makeFunction(name: name) else { throw GPUError.creationFailed("kernel \(name)") }
            return try device.makeComputePipelineState(function: fn)
        }
        brightPipeline = try kernel("bloomBright")
        blurPipeline = try kernel("bloomBlur")
        maskPipeline = try kernel("maskNoise")
    }

    private func texture(_ format: MTLPixelFormat, width: Int, height: Int, label: String) -> MTLTexture? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: max(1, width),
                                                            height: max(1, height), mipmapped: false)
        desc.usage = [.shaderRead, .shaderWrite]
        desc.storageMode = .private
        let t = device.makeTexture(descriptor: desc)
        t?.label = label
        return t
    }

    func encode(into commandBuffer: MTLCommandBuffer, slot: Int, hdr: MTLTexture, uniforms: MTLBuffer,
                settings: ParticleSettings, perf: PerfMonitor) {
        let doTilt = settings.tiltBlur > 0, doMask = settings.maskAmount > 0
        guard doTilt || doMask else { return }
        if doTilt, tilt.first.map({ $0.width != max(1, hdr.width / 4) || $0.height != max(1, hdr.height / 4) }) ?? true {
            tilt = ["Tilt-shift A", "Tilt-shift B"].compactMap {
                texture(.rgba16Float, width: hdr.width / 4, height: hdr.height / 4, label: $0)
            }
        }
        if doMask, mask.map({ $0.width != max(1, hdr.width / 8) || $0.height != max(1, hdr.height / 8) }) ?? true {
            mask = texture(.r16Float, width: hdr.width / 8, height: hdr.height / 8, label: "Image mask noise")
        }

        let pass = MTLComputePassDescriptor()
        perf.attach(.post, slot: slot, to: pass)
        guard let enc = commandBuffer.makeComputeCommandEncoder(descriptor: pass) else { return }
        enc.label = "Post FX prep"
        enc.setBuffer(uniforms, offset: 0, index: Int(BufferIndexParticleUniforms.rawValue))
        let group = MTLSize(width: 16, height: 16, depth: 1)

        if doTilt, tilt.count == 2 {
            let a = tilt[0], b = tilt[1]
            let grid = MTLSize(width: a.width, height: a.height, depth: 1)
            // Blur radius in quarter-resolution texels per tap (9 taps), from px at 1080p.
            let radius = settings.tiltBlur * Float(hdr.height) / 1080 / 4 / 4
            var bu = BloomUniforms(direction: .zero, threshold: 0, radius: radius)
            enc.setComputePipelineState(brightPipeline)
            enc.setTexture(hdr, index: Int(TextureIndexSource.rawValue))
            enc.setTexture(a, index: Int(TextureIndexBloom.rawValue))
            enc.setBytes(&bu, length: MemoryLayout<BloomUniforms>.stride, index: 0)
            enc.dispatchThreads(grid, threadsPerThreadgroup: group)
            enc.memoryBarrier(scope: .textures)
            enc.setComputePipelineState(blurPipeline)
            for (source, dest, direction) in [(a, b, SIMD2<Float>(1, 0)), (b, a, SIMD2<Float>(0, 1))] {
                bu.direction = direction
                enc.setTexture(source, index: Int(TextureIndexSource.rawValue))
                enc.setTexture(dest, index: Int(TextureIndexBloom.rawValue))
                enc.setBytes(&bu, length: MemoryLayout<BloomUniforms>.stride, index: 0)
                enc.dispatchThreads(grid, threadsPerThreadgroup: group)
                enc.memoryBarrier(scope: .textures)
            }
        }
        if doMask, let mask {
            enc.setComputePipelineState(maskPipeline)
            enc.setTexture(mask, index: Int(TextureIndexMaskNoise.rawValue))
            enc.dispatchThreads(MTLSize(width: mask.width, height: mask.height, depth: 1), threadsPerThreadgroup: group)
        }
        enc.endEncoding()
    }
}
