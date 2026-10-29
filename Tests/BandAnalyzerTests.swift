import XCTest
@testable import ParticleVJ

final class BandAnalyzerTests: XCTestCase {
    /// Feeds `seconds` of `signal(t)` in 60 fps-sized chunks, like the render loop.
    @discardableResult
    private func run(_ analyzer: BandAnalyzer, seconds: Double, sampleRate: Float = 48_000,
                     settings: BandSettings = BandSettings(), _ signal: (Double) -> Float) -> AudioBands {
        let chunk = Int(sampleRate / 60)
        var t = 0.0
        var buf = [Float](repeating: 0, count: chunk)
        for _ in 0..<Int(seconds * 60) {
            for i in 0..<chunk {
                buf[i] = signal(t)
                t += 1 / Double(sampleRate)
            }
            buf.withUnsafeBufferPointer {
                analyzer.process($0.baseAddress!, count: chunk, sampleRate: sampleRate, settings: settings)
            }
            analyzer.advanceFrame(dt: 1 / 60, settings: settings, live: true)
        }
        return analyzer.output
    }

    private func sine(_ hz: Double, _ amplitude: Float) -> (Double) -> Float {
        { t in amplitude * Float(sin(2 * .pi * hz * t)) }
    }

    func testSineLandsInItsBandCalibratedToDBFS() {
        let mid = run(BandAnalyzer(), seconds: 0.5, sine(1000, 0.5))
        XCTAssertEqual(mid.decibels.y, -6.02, accuracy: 0.5, "half-scale sine reads −6 dBFS")
        XCTAssertLessThan(mid.decibels.x, -60)
        XCTAssertLessThan(mid.decibels.z, -60)

        let low = run(BandAnalyzer(), seconds: 0.5, sine(70, 0.5))
        XCTAssertEqual(low.decibels.x, -6.02, accuracy: 0.5)
        XCTAssertLessThan(low.decibels.y, -40)

        let high = run(BandAnalyzer(), seconds: 0.5, sine(6000, 0.25))
        XCTAssertEqual(high.decibels.z, -12.04, accuracy: 0.5)
        XCTAssertLessThan(high.decibels.y, -60)
    }

    func testLevelUsesGainThresholdAndSensitivity() {
        var settings = BandSettings()
        // −6 dBFS mid against a −55 threshold and 33 dB range: full level.
        XCTAssertEqual(run(BandAnalyzer(), seconds: 0.5, settings: settings, sine(1000, 0.5)).level.y, 1, accuracy: 0.01)
        // Threshold −20, range 60 (sensitivity 0): (−6 + 20) / 60.
        settings.thresholdDB.y = -20
        settings.sensitivity.y = 0
        XCTAssertEqual(run(BandAnalyzer(), seconds: 0.5, settings: settings, sine(1000, 0.5)).level.y,
                       14 / 60, accuracy: 0.02)
        // Band gain −24 dB pushes it below the threshold.
        settings.gainDB.y = -24
        XCTAssertEqual(run(BandAnalyzer(), seconds: 0.5, settings: settings, sine(1000, 0.5)).level.y, 0)
    }

    func testEdgesMoveContentBetweenBands() {
        var settings = BandSettings()
        settings.midHigh = 800
        let out = run(BandAnalyzer(), seconds: 0.5, settings: settings, sine(1000, 0.5))
        XCTAssertEqual(out.decibels.z, -6.02, accuracy: 0.5)
        XCTAssertLessThan(out.decibels.y, -40)
    }

    func testLowSampleRateClampsHighBandToNyquist() {
        // The owner's webcam mic runs at 16 kHz.
        let out = run(BandAnalyzer(), seconds: 0.5, sampleRate: 16_000, sine(6000, 0.5))
        XCTAssertEqual(out.decibels.z, -6.02, accuracy: 0.5)
    }

    func testKickPatternFiresLowTransientsOncePerHit() {
        let analyzer = BandAnalyzer()
        // 120 BPM "kick": a 60 Hz tone every 0.5 s decaying 20/s (no click; a hard cut-off
        // would be a broadband click the high band rightly hears).
        run(analyzer, seconds: 5) { t in
            let phase = t.truncatingRemainder(dividingBy: 0.5)
            return Float(0.6 * sin(2 * .pi * 60 * phase) * exp(-phase * 20))
        }
        let hits = analyzer.takeHits()
        XCTAssertEqual(Int(hits.x), 10, accuracy: 1, "one low hit per kick")
        XCTAssertLessThanOrEqual(Int(hits.z), 1, "kicks don't trip the high band")
        XCTAssertEqual(analyzer.takeHits(), .zero, "taking resets the count")
    }

    /// Deterministic white noise in −1…1.
    private final class Noise {
        private var state: UInt32 = 12345
        func next() -> Float {
            state = state &* 1_664_525 &+ 1_013_904_223
            return Float(state >> 8) / Float(1 << 23) - 1
        }
    }

    /// 120 BPM kick (60 Hz, decaying 20/s), `amplitude(beat)` per beat.
    private func kick(_ t: Double, amplitude: (Int) -> Double = { _ in 0.6 }) -> Float {
        let phase = t.truncatingRemainder(dividingBy: 0.5)
        return Float(amplitude(Int(t / 0.5)) * sin(2 * .pi * 60 * phase) * exp(-phase * 20))
    }

    func testKicksInRoomNoiseAreAllCaughtWithoutExtras() {
        // Like a webcam mic in a room: noise 30 dB under the kicks, in every band.
        for rate: Float in [48_000, 16_000] {
            let analyzer = BandAnalyzer()
            let noise = Noise()
            run(analyzer, seconds: 10, sampleRate: rate) { t in self.kick(t) + 0.02 * noise.next() }
            let hits = analyzer.takeHits()
            XCTAssertEqual(Int(hits.x), 20, accuracy: 1, "one low hit per kick at \(rate) Hz")
            XCTAssertLessThanOrEqual(Int(hits.z), 2, "noise alone barely fires the high band at \(rate) Hz")
        }
    }

    func testKicksAreCaughtAtChangingVolume() {
        // Beats alternate loud and 18 dB quieter, the whole run at both levels.
        let analyzer = BandAnalyzer()
        let noise = Noise()
        run(analyzer, seconds: 10) { t in
            self.kick(t, amplitude: { $0 % 4 < 2 ? 0.6 : 0.075 }) + 0.003 * noise.next()
        }
        XCTAssertEqual(Int(analyzer.takeHits().x), 20, accuracy: 1)
    }

    func testNoiseAloneDoesNotFire() {
        let analyzer = BandAnalyzer()
        let noise = Noise()
        // The noise starting from silence is a real onset in every band; count after that.
        run(analyzer, seconds: 1) { _ in 0.05 * noise.next() }
        _ = analyzer.takeHits()
        run(analyzer, seconds: 20) { _ in 0.05 * noise.next() }
        let hits = analyzer.takeHits()
        XCTAssertLessThanOrEqual(Int(hits.x + hits.y + hits.z), 4, "misfires over 20 s of noise: \(hits)")
    }

    func testSteadyToneHitsOnlyAtItsStart() {
        let analyzer = BandAnalyzer()
        run(analyzer, seconds: 3, sine(1000, 0.5))
        XCTAssertLessThanOrEqual(analyzer.takeHits().y, 1)
    }

    func testLevelFallsWithReleaseWhenInputStops() {
        let analyzer = BandAnalyzer()
        var settings = BandSettings()
        settings.smoothing = .zero
        run(analyzer, seconds: 0.5, settings: settings, sine(1000, 0.5))
        // No input: falls by e⁻¹ per release time (250 ms for mid).
        for _ in 0..<15 { analyzer.advanceFrame(dt: 1 / 60, settings: settings, live: false) }
        XCTAssertEqual(analyzer.output.level.y, exp(-1), accuracy: 0.03)
        XCTAssertEqual(analyzer.output.decibels.y, -120)
    }

    /// Runs on the render thread, so it must stay cheap: 10 s of 48 kHz audio (937 FFTs).
    func testCostPerFrameIsSmall() {
        let analyzer = BandAnalyzer()
        let start = Date()
        run(analyzer, seconds: 10, sine(440, 0.5))
        let msPerFrame = Date().timeIntervalSince(start) * 1000 / 600
        print("BandAnalyzer: \(String(format: "%.3f", msPerFrame)) ms per 60 fps frame (incl. test signal)")
        XCTAssertLessThan(msPerFrame, 0.5)
    }

    @MainActor
    func testBandParametersAreRegistered() {
        for band in AudioBand.allCases {
            for setting in AudioBand.Setting.allCases {
                let p = ParameterRegistry.definition(band.id(setting))
                XCTAssertFalse(p.modulatable, "\(p.id.rawValue): audio settings aren't modulation targets")
                XCTAssertEqual(p.id.group, "audio")
            }
        }
        XCTAssertEqual(BandSettings(ParameterRegistry().snapshot()).thresholdDB, BandSettings().thresholdDB)
        XCTAssertEqual(BandSettings(ParameterRegistry().snapshot()).release, BandSettings().release)
    }
}
