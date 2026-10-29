import SwiftUI
import XCTest
@testable import ParticleVJ

/// Renders the node view with fake live levels to a PNG (path printed), to check the layout.
@MainActor
final class ModGraphRenderTests: XCTestCase {
    func testRenderGraph() throws {
        let suite = "ParticleVJTests.graph"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let matrix = ModMatrix(defaults: defaults)
        matrix.add(ModRoute(source: .lowHit, target: .depthAmount, depth: 0.4, curve: .exponential))
        matrix.add(ModRoute(source: .lowLevel, target: .cameraDistance, depth: -0.2))
        matrix.add(ModRoute(source: .midLevel, target: .cameraYaw, depth: 0.08))
        matrix.add(ModRoute(source: .highHit, target: .particleSize, depth: 0.3, enabled: false))
        matrix.add(ModRoute(source: .highLevel, target: .depthAmount, depth: 0.15))
        matrix.add(ModRoute(source: .lfo1, target: .cameraRoll, depth: 0.05))
        matrix.add(ModRoute(source: .lfo3, target: .particleSize, depth: -0.1))

        var stats = FrameStats()
        stats.bands.level = SIMD3(0.8, 0.45, 0.2)
        stats.bands.transient = SIMD3(1, 0, 0.6)
        stats.bands.decibels = SIMD3(-14, -22, -31)
        stats.modulation = [Float](repeating: 0, count: ParameterRegistry.definitions.count)
        stats.modulation[ParameterRegistry.index(of: .depthAmount)] = 0.35
        stats.lfos = SIMD4(0.7, -0.4, 0.95, 0)
        stats.lfoCyclePositions = SIMD4(0.12, 0.6, 0.3, 0.8)

        let live = LiveStats()
        live.stats = stats
        let view = ModGraphContent(scrolls: false)
            .environmentObject(live)
            .environmentObject(matrix)
            .environmentObject(ParameterRegistry())
            .frame(width: 1000, height: 760)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.nsImage)
        let tiff = try XCTUnwrap(image.tiffRepresentation)
        let png = try XCTUnwrap(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("modgraph.png")
        try png.write(to: url)
        print("MODGRAPH_PNG \(url.path)")
    }
}
