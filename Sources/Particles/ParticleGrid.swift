/// The stratified grid particles are seeded on: as close to the requested count as fits
/// the area's aspect ratio without a partly filled last row (which would leave a gap).
struct ParticleGrid: Equatable, Sendable {
    let columns: Int
    let rows: Int

    var count: Int { columns * rows }

    /// - Parameters:
    ///   - maxCount: upper bound on columns × rows.
    ///   - aspect: width / height of the covered area, in pixels.
    init(maxCount: Int, aspect: Double) {
        let n = max(1, maxCount)
        let a = aspect.isFinite && aspect > 0 ? aspect : 1
        let cols = max(1, min(n, Int((Double(n) * a).squareRoot().rounded(.down))))
        columns = cols
        rows = max(1, n / cols)
    }
}

/// Where particle homes go in the output frame: the aspect-fit rectangle of the source
/// (so no particles are spent on letterbox bars), in output UV.
struct HomeRect: Equatable, Sendable {
    var x: Float, y: Float, width: Float, height: Float

    static let full = HomeRect(x: 0, y: 0, width: 1, height: 1)

    static func aspectFit(source: SIMD2<Float>, output: SIMD2<Float>) -> HomeRect {
        guard source.x > 0, source.y > 0, output.x > 0, output.y > 0 else { return .full }
        let scale = min(output.x / source.x, output.y / source.y)
        let w = source.x * scale / output.x
        let h = source.y * scale / output.y
        return HomeRect(x: (1 - w) / 2, y: (1 - h) / 2, width: w, height: h)
    }

    var simd: SIMD4<Float> { SIMD4(x, y, width, height) }
}
