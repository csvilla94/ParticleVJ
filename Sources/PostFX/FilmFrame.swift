import simd

/// The parts of film and atmosphere that are the same for every pixel in a frame, worked out
/// once on the CPU (M4.6: the tonemap used to redo these hashes and sines per pixel).
enum FilmFrame {
    /// Up to 3 scratches per frame (24 frames a second), each a thin line at a random x,
    /// sometimes not full height: (x px, width px, y center, reach); width < 0 is a dark
    /// scratch, 0 none.
    static func scratchLines(time: Float, outputSize: SIMD2<Float>, scratches: Float) -> [SIMD4<Float>] {
        let frame = (time * 24).rounded(.down)
        let scale = outputSize.y / 1080
        return (0..<3).map { i in
            let h = hash42(SIMD2(frame, Float(i) * 7))
            guard scratches > 0, h.x <= scratches * 0.6 else { return .zero }
            let width = (1 + 2 * h.z) * scale
            return SIMD4(h.y * outputSize.x, h.z > 0.5 ? width : -width, h.w, 0.25 + 0.75 * h.z)
        }
    }

    /// Each atmosphere layer's drift in cells: ash falls and sways, embers rise.
    static func atmosDrift(time: Float, speed: Float, embers: Bool) -> [SIMD2<Float>] {
        let t = time * speed
        return (0..<3).map { layer in
            let l = Float(layer)
            return SIMD2(0.35 * sin(t * 0.4 + l * 2.1), (embers ? -1 : 1) * (0.25 + 0.2 * l)) * t
        }
    }

    /// The shaders' hash42.
    static func hash42(_ p: SIMD2<Float>) -> SIMD4<Float> {
        func fract(_ v: SIMD4<Float>) -> SIMD4<Float> { v - v.rounded(.down) }
        var q = fract(SIMD4(p.x, p.y, p.x, p.y) * SIMD4(0.1031, 0.1030, 0.0973, 0.1099))
        q += dot(q, SIMD4(q.w, q.z, q.x, q.y) + 33.33)
        return fract((SIMD4(q.x, q.x, q.y, q.z) + SIMD4(q.y, q.z, q.z, q.w)) * SIMD4(q.z, q.y, q.w, q.x))
    }
}
