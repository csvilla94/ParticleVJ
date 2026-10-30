import XCTest
@testable import ParticleVJ

final class FlickerTests: XCTestCase {
    /// A minute of light levels at 60 fps.
    private func levels(_ style: FlickerStyle, amount: Float = 1, speed: Float = 1, seconds: Int = 60) -> [Float] {
        var gen = FlickerGenerator()
        return (0..<(seconds * 60)).map { _ in gen.advance(dt: 1 / 60, style: style, speed: speed, amount: amount).level }
    }

    private func median(_ v: [Float]) -> Float { v.sorted()[v.count / 2] }

    func testAmountZeroIsSteadyLight() {
        for style in FlickerStyle.allCases {
            XCTAssertEqual(Set(levels(style, amount: 0)), [1], style.label)
        }
    }

    func testFailingBulbIsMostlyOnWithBlackouts() {
        let v = levels(.bulb)
        XCTAssertGreaterThan(median(v), 0.9, "mostly on")
        XCTAssertLessThan(v.min()!, 0.05, "goes dead")
        // Several separate drop-outs in a minute, not one long one.
        var dropOuts = 0
        for i in 1..<v.count where v[i] < 0.2 && v[i - 1] >= 0.2 { dropOuts += 1 }
        XCTAssertGreaterThan(dropOuts, 5, "stutters: \(dropOuts)")
    }

    func testCandleWaversAndGutters() {
        let v = levels(.candle)
        XCTAssertGreaterThan(median(v), 0.6)
        XCTAssertLessThanOrEqual(v.max()!, 1.01, "a candle never flashes")
        XCTAssertLessThan(v.min()!, 0.45, "gutters")
        // Smooth between gutters: most frames change only a little.
        let steps = zip(v, v.dropFirst()).map { abs($1 - $0) }
        XCTAssertLessThan(median(steps), 0.03)
    }

    func testLightningIsDarkWithStrikes() {
        let v = levels(.lightning)
        XCTAssertLessThan(median(v), 0.4, "dark between strikes")
        XCTAssertGreaterThan(v.max()!, 1.4, "bright strikes")
        var strikes = 0
        for i in 1..<v.count where v[i] > 1 && v[i - 1] <= 1 { strikes += 1 }
        XCTAssertGreaterThanOrEqual(strikes, 4, "strikes in a minute: \(strikes)")
    }

    func testSpeedMakesEventsMoreFrequent() {
        func dropOuts(_ v: [Float]) -> Int { (1..<v.count).filter { v[$0] < 0.2 && v[$0 - 1] >= 0.2 }.count }
        XCTAssertGreaterThan(dropOuts(levels(.bulb, speed: 3)), dropOuts(levels(.bulb, speed: 0.5)))
    }

    func testLightDriftsAndFlickerIsOffByDefault() {
        var gen = FlickerGenerator()
        var centers = Set<SIMD2<Float>>()
        for _ in 0..<600 { centers.insert(gen.advance(dt: 1 / 60, style: .candle, speed: 1, amount: 1).center) }
        XCTAssertGreaterThan(centers.count, 100, "the light swings")
        let s = ParticleSettings(ParamSnapshot.defaults())
        XCTAssertEqual(s.flicker, FlickerOutput())
        XCTAssertEqual(s.flickerShadows, 0, "no flicker or shadows until it's switched on")
        XCTAssertFalse(ParamSnapshot.defaults().bool(.flickerEnabled))
    }
}

final class ReferenceFourEffectsTests: XCTestCase {
    func testEverythingNewIsOffByDefault() {
        let s = ParticleSettings(ParamSnapshot.defaults())
        XCTAssertEqual(s.saturation, 1)
        XCTAssertEqual(s.edgeColor, .image)
        XCTAssertEqual(s.bloomAmount, 0)
        XCTAssertEqual(s.grain, 0)
        XCTAssertEqual(s.scratches, 0)
        XCTAssertEqual(s.specks, 0)
        XCTAssertEqual(s.atmosAmount, 0)
        XCTAssertEqual(s.blackout, 0)
    }

    func testAudioCanDriveTheNewEffects() {
        for id in [ParamID.particleSaturation, .bloomAmount, .bloomThreshold, .bloomRadius, .filmGrain, .filmScratches,
                   .filmSpecks, .atmosAmount, .atmosSpeed, .atmosSize, .flickerBlackout] {
            XCTAssertTrue(ParameterRegistry.definition(id).modulatable, id.rawValue)
        }
        XCTAssertEqual(EdgeColor.image.tint.w, 0, "Image keeps the picture's own color")
        XCTAssertGreaterThan(EdgeColor.ember.tint.x, 1, "Ember glows above 1 so bloom catches it")
    }
}
