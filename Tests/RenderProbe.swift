import Metal
import XCTest
@testable import ParticleVJ

/// Renders test-signal frames at 128×72 and reads back the output's mean brightness.
final class RenderProbe {
    let gpu: GPUContext
    let renderer: Renderer
    private let perf: PerfMonitor
    private var slot = 0

    init() throws {
        gpu = try GPUContext()
        renderer = try Renderer(gpu: gpu, outputWidth: 128, outputHeight: 72, framesInFlight: 3)
        perf = PerfMonitor(device: gpu.device, framesInFlight: 3)
    }

    /// One frame; returns the passes and the output's mean brightness (0…1, encoded).
    func frame(_ overrides: [ParamID: Float], brightness: Float = 1) throws -> (passes: Set<GPUPass>, mean: Double) {
        let cmd = try XCTUnwrap(gpu.queue.makeCommandBuffer())
        var u = FrameUniforms()
        u.outputSize = SIMD2(128, 72)
        u.brightness = brightness
        let settings = ParticleSettings(ParamSnapshot.defaults(overriding: overrides.merging([.particleCount: 50_000]) { a, _ in a }))
        let result = renderer.encodeFrame(into: cmd, slot: slot, uniforms: u, video: nil, mode: .particles,
                                          particleSettings: settings, dt: 1 / 60, perf: perf)
        let out = renderer.outputTexture
        let buffer = try XCTUnwrap(gpu.device.makeBuffer(length: out.width * out.height * 4, options: .storageModeShared))
        let blit = try XCTUnwrap(cmd.makeBlitCommandEncoder())
        blit.copy(from: out, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
                  sourceSize: MTLSize(width: out.width, height: out.height, depth: 1), to: buffer,
                  destinationOffset: 0, destinationBytesPerRow: out.width * 4, destinationBytesPerImage: out.width * out.height * 4)
        blit.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()
        XCTAssertNil(cmd.error)
        slot = (slot + 1) % 3
        let bytes = UnsafeBufferPointer(start: buffer.contents().assumingMemoryBound(to: UInt8.self), count: buffer.length)
        var sum = 0
        for i in stride(from: 0, to: bytes.count, by: 4) { sum += Int(bytes[i]) + Int(bytes[i + 1]) + Int(bytes[i + 2]) }
        return (result.passes, Double(sum) / Double(bytes.count / 4 * 3 * 255))
    }
}
