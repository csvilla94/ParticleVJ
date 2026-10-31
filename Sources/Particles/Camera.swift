import simd

/// Perspective camera orbiting the particle plane (1 unit tall, centered on the origin,
/// z toward the viewer). At yaw 0, pitch 0, distance 1 the plane exactly fills the view,
/// so the default framing matches the flat output; moving it reveals depth (parallax).
struct ParticleCamera: Equatable, Sendable {
    var yawDegrees: Float = 0
    var pitchDegrees: Float = 0
    /// Multiple of the fit distance: < 1 is closer, > 1 further away.
    var distance: Float = 1
    var fovDegrees: Float = 40
    /// Sideways / vertical shift of the view, in frame heights (TouchDesigner-style pan: the
    /// camera and its pivot move together in the view plane).
    var panX: Float = 0
    var panY: Float = 0
    /// Spin around the view axis (the middle of the screen), degrees.
    var rollDegrees: Float = 0

    /// Distance at which a plane one unit tall fills the vertical field of view.
    var fitDistance: Float { 0.5 / tan(fovDegrees * .pi / 360) }

    /// World → view: the camera at the origin looking down −z.
    var view: simd_float4x4 {
        let eye = fitDistance * max(distance, 0.05)
        return Self.translation(panX, panY, -eye)
            * Self.rotationZ(rollDegrees * .pi / 180)
            * Self.rotationX(pitchDegrees * .pi / 180)
            * Self.rotationY(yawDegrees * .pi / 180)
    }

    func viewProjection(aspect: Float) -> simd_float4x4 {
        Self.perspective(fovY: fovDegrees * .pi / 180, aspect: aspect, near: 0.01, far: 100) * view
    }

    // Column-major matrices for Metal's clip space (z in 0…1).
    static func perspective(fovY: Float, aspect: Float, near: Float, far: Float) -> simd_float4x4 {
        let y = 1 / tan(fovY / 2)
        let x = y / aspect
        let z = far / (near - far)
        return simd_float4x4(columns: (
            SIMD4(x, 0, 0, 0),
            SIMD4(0, y, 0, 0),
            SIMD4(0, 0, z, -1),
            SIMD4(0, 0, z * near, 0)))
    }

    static func translation(_ x: Float, _ y: Float, _ z: Float) -> simd_float4x4 {
        var m = matrix_identity_float4x4
        m.columns.3 = SIMD4(x, y, z, 1)
        return m
    }

    static func rotationX(_ a: Float) -> simd_float4x4 {
        simd_float4x4(columns: (
            SIMD4(1, 0, 0, 0),
            SIMD4(0, cos(a), sin(a), 0),
            SIMD4(0, -sin(a), cos(a), 0),
            SIMD4(0, 0, 0, 1)))
    }

    static func rotationZ(_ a: Float) -> simd_float4x4 {
        simd_float4x4(columns: (
            SIMD4(cos(a), sin(a), 0, 0),
            SIMD4(-sin(a), cos(a), 0, 0),
            SIMD4(0, 0, 1, 0),
            SIMD4(0, 0, 0, 1)))
    }

    static func rotationY(_ a: Float) -> simd_float4x4 {
        simd_float4x4(columns: (
            SIMD4(cos(a), 0, -sin(a), 0),
            SIMD4(0, 1, 0, 0),
            SIMD4(sin(a), 0, cos(a), 0),
            SIMD4(0, 0, 0, 1)))
    }
}
