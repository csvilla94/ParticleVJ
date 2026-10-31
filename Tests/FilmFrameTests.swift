import XCTest
@testable import ParticleVJ

/// M4.6: the per-frame film and atmosphere values the tonemap reads instead of hashing per pixel.
final class FilmFrameTests: XCTestCase {
    private let size = SIMD2<Float>(3840, 2160)

    func testNoScratchesWhenOff() {
        for t in stride(from: Float(0), to: 10, by: 0.37) {
            XCTAssertEqual(FilmFrame.scratchLines(time: t, outputSize: size, scratches: 0), [.zero, .zero, .zero])
        }
    }

    func testScratchesAppearOnScreenAndHoldFor24thOfASecond() {
        var seen = 0
        for frame in 0..<200 {
            let t = Float(frame) / 24 + 0.01
            let lines = FilmFrame.scratchLines(time: t, outputSize: size, scratches: 1)
            XCTAssertEqual(lines, FilmFrame.scratchLines(time: t + 0.02, outputSize: size, scratches: 1))
            for l in lines where l.y != 0 {
                seen += 1
                XCTAssertTrue((0...size.x).contains(l.x))
                XCTAssertTrue((2...6).contains(abs(l.y)), "width \(l.y) px at 4K")
                XCTAssertTrue((0.25...1).contains(l.w))
            }
        }
        XCTAssertGreaterThan(seen, 100)   // about 60 % of the 600 chances
        XCTAssertLessThan(seen, 500)
    }

    func testAshFallsEmbersRise() {
        let ash = FilmFrame.atmosDrift(time: 10, speed: 1, embers: false)
        let embers = FilmFrame.atmosDrift(time: 10, speed: 1, embers: true)
        for layer in 0..<3 {
            XCTAssertGreaterThan(ash[layer].y, 0)
            XCTAssertLessThan(embers[layer].y, 0)
        }
        XCTAssertGreaterThan(ash[2].y, ash[0].y)   // nearer layers move faster
    }
}
