import XCTest
@testable import ParticleVJ

/// Palette cycle: Clip colors and every palette in turn, held for the interval, crossfaded.
final class PaletteCycleTests: XCTestCase {
    private func run(_ c: inout PaletteCycle, seconds: Double, chosen: Int = 0, steps: Int = 4,
                     minutes: Float = 10, fade: Float = 10, enabled: Bool = true) {
        var t = 0.0
        while t < seconds - 1e-9 {
            let dt = min(1.0 / 60, seconds - t)
            c.advance(dt: dt, enabled: enabled, chosen: chosen, steps: steps, minutes: minutes, fadeSeconds: fade)
            t += dt
        }
    }

    func testOffShowsTheChosenPalette() {
        var c = PaletteCycle()
        run(&c, seconds: 1200, chosen: 2, enabled: false)
        XCTAssertEqual(c.current, 2)
        XCTAssertEqual(c.blend, 0)
    }

    func testHoldsThenFadesToTheNextThenSettles() {
        var c = PaletteCycle()
        run(&c, seconds: 599)
        XCTAssertEqual(c.current, 0)
        XCTAssertEqual(c.blend, 0)
        XCTAssertEqual(c.secondsToNext, 1, accuracy: 0.05)
        run(&c, seconds: 6)            // 5 s into a 10 s crossfade
        XCTAssertEqual(c.current, 0)
        XCTAssertEqual(c.next, 1)
        XCTAssertEqual(c.blend, 0.5, accuracy: 0.05)
        run(&c, seconds: 6)
        XCTAssertEqual(c.current, 1)
        XCTAssertEqual(c.blend, 0)
    }

    func testIncludesClipColorsAndWrapsAround() {
        var c = PaletteCycle()
        var seen: [Int] = []
        for _ in 0..<5 {
            run(&c, seconds: 61, chosen: 2, minutes: 1, fade: 0)
            seen.append(c.current)
        }
        XCTAssertEqual(seen, [3, 0, 1, 2, 3])   // 0 = Clip colors
    }

    func testPickingAPaletteStartsOver() {
        var c = PaletteCycle()
        run(&c, seconds: 300)
        run(&c, seconds: 1, chosen: 3)
        XCTAssertEqual(c.current, 3)
        XCTAssertEqual(c.secondsToNext, 599, accuracy: 0.05)
    }

    func testSettingsGetBothPalettesWhileFading() {
        var c = PaletteCycle()
        run(&c, seconds: 605, chosen: 1)
        var s = ParticleSettings(ParamSnapshot.defaults(overriding: [.colorPalette: 1]))
        c.apply(to: &s)
        XCTAssertEqual(s.palette, 1)
        XCTAssertEqual(s.paletteNext, 2)
        XCTAssertGreaterThan(s.paletteBlend, 0)
    }
}
