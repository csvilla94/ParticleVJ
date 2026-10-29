import XCTest
@testable import ParticleVJ

final class OutputAndStatsTests: XCTestCase {
    func testResolutionPresets() {
        XCTAssertTrue(OutputResolution.hd1080.size(customWidth: 0, customHeight: 0) == (1920, 1080))
        XCTAssertTrue(OutputResolution.qhd1440.size(customWidth: 0, customHeight: 0) == (2560, 1440))
        XCTAssertTrue(OutputResolution.uhd4K.size(customWidth: 0, customHeight: 0) == (3840, 2160))
        XCTAssertTrue(OutputResolution.custom.size(customWidth: 1280, customHeight: 720) == (1280, 720))
    }

    @MainActor
    func testCustomSizeIsWholePixelsAndClamped() {
        let registry = ParameterRegistry()
        registry.set(.outputCustomWidth, 1280.6)
        XCTAssertEqual(registry.value(.outputCustomWidth), 1281)
        registry.set(.outputCustomHeight, 99_999)
        XCTAssertEqual(registry.value(.outputCustomHeight), 4320)
        XCTAssertEqual(registry.value(.outputResolution), OutputResolution.uhd4K.rawValue)
        XCTAssertEqual(registry.value(.outputAlpha), 0)
    }

    func testGPUWindowAveragesOnlyPassesThatRan() {
        var w = GPUWindow()
        w.frames = 4
        w.frameMsSum = 8
        w.frameMsMax = 5
        w.passMsSum[GPUPass.source.rawValue] = 2
        w.passCount[GPUPass.source.rawValue] = 4
        let t = w.timing
        XCTAssertEqual(t.frameMs, 2)
        XCTAssertEqual(t.frameMaxMs, 5)
        XCTAssertEqual(t.passMs[GPUPass.source.rawValue], 0.5)
        XCTAssertEqual(t.passMs[GPUPass.simulate.rawValue], 0, "a pass that never ran reads zero")
        XCTAssertEqual(GPUWindow().timing.frameMs, 0, "an empty window must not divide by zero")
        XCTAssertEqual(t.workMs, 0.5, "work is the sum of timed passes, not the command buffer span")
    }

    func testTryExchangeSwapsAndReturnsOld() {
        let box = TryLockBox(1)
        XCTAssertEqual(box.tryExchange(2), 1)
        XCTAssertEqual(box.get(), 2)
    }
}
