import Metal
import XCTest
@testable import ParticleVJ

/// Person cut-out (owner request, 2026-11-08): Apple Vision's mask cuts particles.
final class PersonCutoutTests: XCTestCase {
    func testSettingsFollowTheControls() {
        let s = ParticleSettings(ParamSnapshot.defaults(overriding: [.personMode: Float(PersonModeRemove.rawValue),
                                                                     .personAmount: 0.5]))
        XCTAssertEqual(s.personMode, PersonModeRemove)
        XCTAssertEqual(s.personAmount, 0.5)
        XCTAssertEqual(ParticleSettings(ParamSnapshot.defaults()).personMode, PersonModeOff, "off by default")
    }

    func testCutOutIsPartOfALook() {
        XCTAssertTrue(Preset.isIncluded(.personMode))
        XCTAssertTrue(Preset.isIncluded(.personAmount))
    }

    /// Vision runs on its own thread and publishes a mask for the source it was given.
    func testSegmenterPublishesAMask() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let segmenter = try PersonSegmenter(device: device)
        let w = PersonSegmenter.inputWidth, h = PersonSegmenter.inputHeight
        var pixels = [UInt8](repeating: 128, count: w * h * 4)
        segmenter.inputTexture.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0,
                                       withBytes: &pixels, bytesPerRow: w * 4)
        segmenter.activate()
        XCTAssertTrue(segmenter.tryClaimInput())
        XCTAssertFalse(segmenter.tryClaimInput(), "busy until Vision has read the input")
        segmenter.inputWritten(sourceID: 7)
        let deadline = Date().addingTimeInterval(10)
        var mask: DepthMap?
        while mask == nil, Date() < deadline {
            mask = segmenter.latest.get()
            if mask == nil { Thread.sleep(forTimeInterval: 0.05) }
        }
        let result = try XCTUnwrap(mask, "no mask within 10 s (state \(segmenter.state.get()))")
        XCTAssertEqual(result.sourceID, 7)
        XCTAssertGreaterThan(result.texture.width, 0)
        XCTAssertEqual(result.texture.pixelFormat, .r8Unorm)
        XCTAssertTrue(segmenter.tryClaimInput(), "free again after the mask")
    }
}
