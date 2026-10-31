import Metal
import XCTest
@testable import ParticleVJ

/// Feedback trails (M3.2): light lingers after the particles that left it are gone, fades
/// with Decay, and starts over on a reset.
final class TrailsTests: XCTestCase {
    private var gpu: GPUContext!
    private var renderer: Renderer!
    private var perf: PerfMonitor!
    private var slot = 0

    override func setUpWithError() throws {
        gpu = try GPUContext()
        renderer = try Renderer(gpu: gpu, outputWidth: 128, outputHeight: 72, framesInFlight: 3)
        perf = PerfMonitor(device: gpu.device, framesInFlight: 3)
    }

    /// Renders one frame of the test signal; returns the passes and the output's mean brightness (0…1).
    private func frame(_ overrides: [ParamID: Float]) throws -> (passes: Set<GPUPass>, mean: Double) {
        let cmd = try XCTUnwrap(gpu.queue.makeCommandBuffer())
        var u = FrameUniforms()
        u.outputSize = SIMD2(128, 72)
        u.brightness = 1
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

    func testTrailPassRunsOnlyWhenTurnedUp() throws {
        XCTAssertFalse(try frame([:]).passes.contains(.trails))
        XCTAssertTrue(try frame([.trailsAmount: 1]).passes.contains(.trails))
        XCTAssertTrue(try frame([.trailsAmount: 1, .trailsHalfRes: 1]).passes.contains(.trails))
    }

    func testLightLingersFadesAndResets() throws {
        let trails: [ParamID: Float] = [.trailsAmount: 1, .trailsDecay: 0.99, .trailsBlur: 0]
        let lit = try frame(trails).mean
        XCTAssertGreaterThan(lit, 0.1, "the test signal is visible")

        // The particles vanish (Opacity 0): without trails the frame goes black...
        XCTAssertLessThan(try frame([.particleOpacity: 0]).mean, 0.005)
        // ...with trails, after a frame with light, it lingers and fades.
        _ = try frame(trails)
        let gone = trails.merging([.particleOpacity: 0]) { $1 }
        let first = try frame(gone).mean
        XCTAssertGreaterThan(first, lit * 0.8, "trail holds the last light")
        var later = first
        for _ in 0..<60 { later = try frame(gone).mean }
        XCTAssertLessThan(later, first * 0.9, "and fades")
        XCTAssertGreaterThan(later, 0.01, "slowly at Decay 0.99")

        // A new clip starts over.
        renderer.resetTrails()
        XCTAssertLessThan(try frame(gone).mean, 0.005)
    }
}
