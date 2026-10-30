import Metal
import XCTest
@testable import ParticleVJ

/// The source copy and its mips only run when the picture changes (optimization pass).
final class RendererTests: XCTestCase {
    func testUnchangedVideoFrameSkipsSourceAndMips() throws {
        let gpu = try GPUContext()
        let renderer = try Renderer(gpu: gpu, outputWidth: 128, outputHeight: 72, framesInFlight: 3)
        let perf = PerfMonitor(device: gpu.device, framesInFlight: 3)
        let settings = ParticleSettings(ParamSnapshot.defaults(overriding: [.particleCount: 100_000]))

        func videoTexture() throws -> MTLTexture {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 64, height: 36, mipmapped: false)
            desc.usage = .shaderRead
            return try XCTUnwrap(gpu.device.makeTexture(descriptor: desc))
        }

        var slot = 0
        func frame(_ video: MTLTexture?, fill: UInt32 = 0) throws -> Set<GPUPass> {
            let cmd = try XCTUnwrap(gpu.queue.makeCommandBuffer())
            var u = FrameUniforms()
            u.outputSize = SIMD2(128, 72)
            u.fillMode = fill
            if let video {
                u.hasVideo = 1
                u.videoSize = SIMD2(UInt32(video.width), UInt32(video.height))
            }
            let result = renderer.encodeFrame(into: cmd, slot: slot, uniforms: u, video: video, mode: .particles,
                                              particleSettings: settings, dt: 1 / 60, perf: perf)
            cmd.commit()
            cmd.waitUntilCompleted()
            slot = (slot + 1) % 3
            return result.passes
        }

        let a = try videoTexture()
        XCTAssertTrue(try frame(a).isSuperset(of: [.source, .mips]), "first frame of a clip")
        XCTAssertTrue(try frame(a).isDisjoint(with: [.source, .mips]), "repeated frame: skipped")
        XCTAssertTrue(try frame(a).contains(.particles), "particles still simulate and draw")
        XCTAssertTrue(try frame(try videoTexture()).contains(.source), "new frame")
        let b = try videoTexture()
        _ = try frame(b)
        XCTAssertTrue(try frame(b, fill: 1).contains(.source), "fit changed")
        XCTAssertTrue(try frame(nil).contains(.source), "test signal animates every frame")
        XCTAssertTrue(try frame(nil).contains(.source))
        try renderer.resize(width: 160, height: 90)
        _ = try frame(b)
        XCTAssertTrue(try frame(b).isDisjoint(with: [.source]), "after a resize, redrawn once then skipped again")
    }
}

final class BloomPassTests: XCTestCase {
    func testBloomRunsOnlyWhenTurnedUp() throws {
        let gpu = try GPUContext()
        let renderer = try Renderer(gpu: gpu, outputWidth: 128, outputHeight: 72, framesInFlight: 3)
        let perf = PerfMonitor(device: gpu.device, framesInFlight: 3)
        func passes(_ overrides: [ParamID: Float]) throws -> Set<GPUPass> {
            let cmd = try XCTUnwrap(gpu.queue.makeCommandBuffer())
            var u = FrameUniforms()
            u.outputSize = SIMD2(128, 72)
            let settings = ParticleSettings(ParamSnapshot.defaults(overriding: overrides.merging([.particleCount: 50_000]) { a, _ in a }))
            let result = renderer.encodeFrame(into: cmd, slot: 0, uniforms: u, video: nil, mode: .particles,
                                              particleSettings: settings, dt: 1 / 60, perf: perf)
            cmd.commit()
            cmd.waitUntilCompleted()
            XCTAssertNil(cmd.error)
            return result.passes
        }
        XCTAssertFalse(try passes([:]).contains(.bloom))
        XCTAssertTrue(try passes([.bloomAmount: 1, .filmGrain: 1, .atmosAmount: 1, .filmScratches: 1]).contains(.bloom))
    }
}
