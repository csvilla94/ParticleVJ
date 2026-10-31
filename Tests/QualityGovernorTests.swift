import XCTest
@testable import ParticleVJ

/// Auto quality (M4.4).
final class QualityGovernorTests: XCTestCase {
    /// Windows at 60 fps target: `fps` and the longest frame gap (16.7 ms = smooth).
    private func feed(_ g: inout QualityGovernor, fps: Double = 60, frameMax: Double = 17, times: Int = 1) {
        for _ in 0..<times { _ = g.update(fps: fps, targetFPS: 60, frameMaxMs: frameMax) }
    }

    func testDroppedFramesLowerAtOnceAndStutterNeedsTwoWindows() {
        var g = QualityGovernor()
        XCTAssertTrue(g.update(fps: 48, targetFPS: 60, frameMaxMs: 40))
        XCTAssertEqual(g.level, 1)
        XCTAssertEqual(g.events.last?.lowered, true)

        var h = QualityGovernor()
        feed(&h, frameMax: 45)
        XCTAssertEqual(h.level, 0, "one hitch could be anything")
        feed(&h, frameMax: 45)
        XCTAssertEqual(h.level, 1)
    }

    func testSmoothFramesNeverLowerWhateverTheGPUTime() {
        var g = QualityGovernor()
        feed(&g, times: 300)
        XCTAssertEqual(g.level, 0)
        XCTAssertTrue(g.events.isEmpty)
    }

    func testSettlesBetweenStepsAndStopsAtTheBottom() {
        var g = QualityGovernor()
        feed(&g, fps: 40)
        XCTAssertEqual(g.level, 1)
        feed(&g, fps: 40, times: 2)
        XCTAssertEqual(g.level, 1, "two windows to settle after a change")
        feed(&g, fps: 40, times: 200)
        XCTAssertEqual(g.level, QualityLevel.ladder.count - 1)
        XCTAssertTrue(g.current.trailsHalfRes)
    }

    func testTriesRaisingAfterCalmAndBacksOffWhenThatWasTooEager() {
        var g = QualityGovernor()
        feed(&g, fps: 40)                    // → 1
        feed(&g, times: 2)                   // settle
        feed(&g, times: QualityGovernor.initialCalm - 1)
        XCTAssertEqual(g.level, 1)
        feed(&g)
        XCTAssertEqual(g.level, 0, "raised after a calm stretch")
        XCTAssertEqual(g.events.last?.lowered, false)

        // Frames drop again right after: back down, and twice the calm before the next try.
        feed(&g, times: 2)                   // settle
        feed(&g, fps: 50)                    // → 1
        XCTAssertEqual(g.calmNeeded, QualityGovernor.initialCalm * 2)
        feed(&g, times: 2)
        feed(&g, times: QualityGovernor.initialCalm * 2 - 1)
        XCTAssertEqual(g.level, 1)
        feed(&g)
        XCTAssertEqual(g.level, 0)
    }

    func testLevelsApplyToTheFrameSettings() {
        var s = ParticleSettings(ParamSnapshot.defaults(overriding: [.particleCount: 1_000_000, .particleSize: 4]))
        QualityLevel.ladder[3].apply(to: &s)
        XCTAssertEqual(s.requestedCount, 500_000)
        XCTAssertEqual(s.size, 4)
        var small = ParticleSettings(ParamSnapshot.defaults(overriding: [.particleCount: 60_000]))
        QualityLevel.ladder[6].apply(to: &small)
        XCTAssertEqual(small.requestedCount, 50_000, "never below the Count slider's minimum")
        var last = ParticleSettings(ParamSnapshot.defaults(overriding: [.particleSize: 4]))
        QualityLevel.ladder.last!.apply(to: &last)
        XCTAssertEqual(last.size, 3.2, accuracy: 1e-5)
        XCTAssertTrue(last.trailHalfRes)
        XCTAssertEqual(QualityLevel.ladder[0].summary, "")
        XCTAssertEqual(QualityLevel.ladder[2].summary, "count 64 %")
    }

    func testResetGoesBackToFullAndIsNotPartOfPresets() {
        var g = QualityGovernor()
        feed(&g, fps: 30)
        g.reset()
        XCTAssertEqual(g.level, 0)
        XCTAssertFalse(Preset.isIncluded(.governorEnabled))
    }
}
