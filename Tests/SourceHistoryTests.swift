import Metal
import XCTest
@testable import ParticleVJ

/// Delay (owner request, 2026-11-19): particles from the picture a moment ago.
final class SourceHistoryTests: XCTestCase {
    func testKeepsTheRecentPastAndPicksTheRightMoment() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let queue = try XCTUnwrap(device.makeCommandQueue())
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 3840, height: 2160, mipmapped: true)
        desc.usage = [.shaderRead, .renderTarget, .pixelFormatView]
        desc.storageMode = .private
        let source = try XCTUnwrap(device.makeTexture(descriptor: desc))
        let history = SourceHistory(device: device)

        // Delay 0: nothing kept, nothing returned.
        let cmd0 = try XCTUnwrap(queue.makeCommandBuffer())
        XCTAssertNil(history.update(into: cmd0, source: source, delay: 0, time: 0))
        cmd0.commit()

        // Three seconds of 60 fps frames with a 2 s delay.
        var last: (texture: MTLTexture, level: Int)?
        for frame in 0...180 {
            let cmd = try XCTUnwrap(queue.makeCommandBuffer())
            last = history.update(into: cmd, source: source, delay: 2, time: Double(frame) / 60)
            cmd.commit()
        }
        let got = try XCTUnwrap(last)
        XCTAssertEqual(got.level, 2, "4K is stored at its quarter-size mip")
        XCTAssertEqual(got.texture.width, 960)
        XCTAssertEqual(got.texture.pixelFormat, .bgra8Unorm_srgb, "read as linear light, like the live source")
        XCTAssertEqual(try XCTUnwrap(history.pickedTime(delay: 2, now: 3)), 1, accuracy: 1 / 30 + 1e-9)
        XCTAssertEqual(history.span, 3, accuracy: 0.05)
        // Asking further back than the history holds gives the oldest frame.
        XCTAssertEqual(try XCTUnwrap(history.pickedTime(delay: 3.9, now: 3)), 0, accuracy: 1e-9)

        // A new clip forgets the past.
        history.reset()
        XCTAssertNil(history.pickedTime(delay: 1, now: 3))
    }
}
