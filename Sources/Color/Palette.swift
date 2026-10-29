import Metal
import SwiftUI

/// A color gradient particles can be tinted with. Stops are sRGB colors at positions 0…1;
/// the gradient is interpolated in sRGB (it reads more evenly than linear) and baked into
/// one 256-texel row of the palette texture.
struct Palette: Identifiable, Sendable {
    struct Stop: Sendable {
        let position: Float
        let rgb: SIMD3<UInt8>
    }

    let name: String
    let stops: [Stop]

    var id: String { name }

    init(_ name: String, _ stops: [(Float, String)]) {
        self.name = name
        self.stops = stops.map { Stop(position: $0.0, rgb: Self.rgb(hex: $0.1)) }.sorted { $0.position < $1.position }
    }

    /// sRGB color at `t` (0…1).
    func color(at t: Float) -> SIMD3<Float> {
        let t = min(max(t, 0), 1)
        guard let upper = stops.firstIndex(where: { $0.position >= t }) else { return Self.float(stops.last!.rgb) }
        guard upper > 0 else { return Self.float(stops[0].rgb) }
        let a = stops[upper - 1], b = stops[upper]
        let span = max(b.position - a.position, 1e-6)
        let f = (t - a.position) / span
        return Self.float(a.rgb) + (Self.float(b.rgb) - Self.float(a.rgb)) * f
    }

    /// For the UI swatch: the same stops as a SwiftUI gradient.
    var gradient: Gradient {
        Gradient(stops: stops.map { stop in
            let c = Self.float(stop.rgb)
            return .init(color: Color(.sRGB, red: Double(c.x), green: Double(c.y), blue: Double(c.z)),
                         location: CGFloat(stop.position))
        })
    }

    static func rgb(hex: String) -> SIMD3<UInt8> {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        let value = UInt32(digits, radix: 16) ?? 0
        return SIMD3(UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF))
    }

    private static func float(_ c: SIMD3<UInt8>) -> SIMD3<Float> { SIMD3<Float>(c) / 255 }
}

enum PaletteTexture {
    static let width = 256

    /// One row per palette, rgba8 sRGB so samples come back linear. Uploaded once at
    /// startup; nothing about palettes is uploaded per frame.
    static func make(device: MTLDevice, palettes: [Palette]) throws -> MTLTexture {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: width,
                                                            height: palettes.count, mipmapped: false)
        desc.usage = .shaderRead
        desc.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: desc) else { throw GPUError.creationFailed("palette texture") }
        texture.label = "Palettes (\(palettes.count))"
        var bytes = [UInt8](repeating: 255, count: width * palettes.count * 4)
        for (row, palette) in palettes.enumerated() {
            for x in 0..<width {
                let c = palette.color(at: Float(x) / Float(width - 1))
                let i = (row * width + x) * 4
                bytes[i] = UInt8((c.x * 255).rounded())
                bytes[i + 1] = UInt8((c.y * 255).rounded())
                bytes[i + 2] = UInt8((c.z * 255).rounded())
            }
        }
        texture.replace(region: MTLRegionMake2D(0, 0, width, palettes.count), mipmapLevel: 0,
                        withBytes: bytes, bytesPerRow: width * 4)
        return texture
    }

    /// Texture v coordinate of a palette's row center.
    static func v(row: Int, count: Int) -> Float { (Float(row) + 0.5) / Float(max(count, 1)) }
}
