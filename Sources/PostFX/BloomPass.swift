import Metal

/// Bloom (reference 4): bright pass from the HDR particle light at quarter resolution, then a
/// horizontal and a vertical Gaussian blur, all in one compute encoder (one timed pass). The
/// tonemap adds the result. Skipped entirely when Bloom is 0.
final class BloomPass {
    private let brightPipeline: MTLComputePipelineState
    private let blurPipeline: MTLComputePipelineState

    init(device: MTLDevice, library: MTLLibrary) throws {
        func kernel(_ name: String) throws -> MTLComputePipelineState {
            guard let fn = library.makeFunction(name: name) else { throw GPUError.creationFailed("kernel \(name)") }
            return try device.makeComputePipelineState(function: fn)
        }
        brightPipeline = try kernel("bloomBright")
        blurPipeline = try kernel("bloomBlur")
    }

    /// Writes the glow into `targets.bloomA` (using bloomB as scratch).
    func encode(into commandBuffer: MTLCommandBuffer, slot: Int, hdr: MTLTexture, targets: OutputTargets,
                uniforms: MTLBuffer, threshold: Float, radius: Float, perf: PerfMonitor) {
        let pass = MTLComputePassDescriptor()
        perf.attach(.bloom, slot: slot, to: pass)
        guard let enc = commandBuffer.makeComputeCommandEncoder(descriptor: pass) else { return }
        enc.label = "Bloom"
        let a = targets.bloomA, b = targets.bloomB
        let grid = MTLSize(width: a.width, height: a.height, depth: 1)
        let group = MTLSize(width: 16, height: 16, depth: 1)
        var bu = BloomUniforms(direction: SIMD2(0, 0), threshold: threshold, radius: radius)

        enc.setComputePipelineState(brightPipeline)
        enc.setTexture(hdr, index: Int(TextureIndexSource.rawValue))
        enc.setTexture(a, index: Int(TextureIndexBloom.rawValue))
        enc.setBuffer(uniforms, offset: 0, index: Int(BufferIndexParticleUniforms.rawValue))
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
        enc.endEncoding()
    }
}
