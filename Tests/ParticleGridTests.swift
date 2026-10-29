import XCTest
@testable import ParticleVJ

final class ParticleGridTests: XCTestCase {
    func testGridNeverExceedsRequestAndHasNoPartialRow() {
        for (count, aspect) in [(1_000_000, 16.0 / 9.0), (100_000, 1.0), (4_000_000, 2.39), (123_457, 0.5625)] {
            let grid = ParticleGrid(maxCount: count, aspect: aspect)
            XCTAssertLessThanOrEqual(grid.count, count)
            XCTAssertEqual(grid.count, grid.columns * grid.rows)
            // Close to the request: within one row's worth.
            XCTAssertGreaterThan(grid.count, count - grid.columns - 1)
            // Cells are roughly square in pixels.
            let cellAspect = (aspect / Double(grid.columns)) / (1.0 / Double(grid.rows))
            XCTAssertEqual(cellAspect, 1, accuracy: 0.05, "count \(count) aspect \(aspect)")
        }
    }

    func testGridHandlesDegenerateInput() {
        let grid = ParticleGrid(maxCount: 0, aspect: .nan)
        XCTAssertEqual(grid.count, 1)
    }

    func testHomeRectAspectFit() {
        let output = SIMD2<Float>(3840, 2160)
        XCTAssertEqual(HomeRect.aspectFit(source: SIMD2(1920, 1080), output: output), .full)
        // 4:3 source in 16:9 output: pillarboxed, centered.
        let r = HomeRect.aspectFit(source: SIMD2(1440, 1080), output: output)
        XCTAssertEqual(r.height, 1, accuracy: 1e-6)
        XCTAssertEqual(r.width, 0.75, accuracy: 1e-6)
        XCTAssertEqual(r.x, 0.125, accuracy: 1e-6)
        XCTAssertEqual(HomeRect.aspectFit(source: SIMD2(0, 0), output: output), .full)
    }

    func testParticleStructMatchesShaderLayout() {
        XCTAssertEqual(MemoryLayout<Particle>.stride, 48)
        XCTAssertEqual(MemoryLayout<ParticleUniforms>.stride % 16, 0)
    }
}
