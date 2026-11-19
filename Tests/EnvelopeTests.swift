import SwiftUI
import XCTest
@testable import ParticleVJ

/// ADSR on a route (owner request, 2026-11-19).
final class EnvelopeTests: XCTestCase {
    private func env(_ a: Float, _ d: Float, _ s: Float, _ r: Float) -> ModEnvelope {
        var e = ModEnvelope()
        (e.attack, e.decay, e.sustain, e.release) = (a, d, s, r)
        (e.attackCurve, e.decayCurve, e.releaseCurve) = (0, 0, 0)
        e.threshold = 0.5
        return e
    }

    /// Runs `seconds` at 1 kHz with the source at `x`; returns the last level.
    private func run(_ state: inout EnvelopeState, _ e: ModEnvelope, x: Float, seconds: Float) -> Float {
        var level: Float = 0
        for _ in 0..<Int((seconds * 1000).rounded()) { level = state.step(e, x: x, dt: 0.001) }
        return level
    }

    func testAttackDecaySustainRelease() {
        let e = env(0.1, 0.2, 0.4, 0.3)
        var s = EnvelopeState()
        XCTAssertEqual(run(&s, e, x: 0, seconds: 0.1), 0, "nothing until the trigger")
        XCTAssertEqual(run(&s, e, x: 1, seconds: 0.05), 0.5, accuracy: 0.02, "halfway up the attack")
        XCTAssertEqual(run(&s, e, x: 1, seconds: 0.05), 1, accuracy: 0.02, "peak at the end of the attack")
        XCTAssertEqual(run(&s, e, x: 1, seconds: 0.1), 0.7, accuracy: 0.02, "halfway down the decay")
        XCTAssertEqual(run(&s, e, x: 1, seconds: 1), 0.4, accuracy: 1e-5, "holds sustain while the sound lasts")
        XCTAssertEqual(run(&s, e, x: 0, seconds: 0.15), 0.2, accuracy: 0.02, "halfway through the release")
        XCTAssertEqual(run(&s, e, x: 0, seconds: 0.2), 0, "silent after the release")
    }

    func testRetriggerStartsFromWhereItIs() {
        let e = env(0.1, 0.1, 0.5, 1)
        var s = EnvelopeState()
        _ = run(&s, e, x: 1, seconds: 0.5)
        let mid = run(&s, e, x: 0, seconds: 0.5)   // halfway through release: 0.25
        XCTAssertEqual(mid, 0.25, accuracy: 0.02)
        let next = s.step(e, x: 1, dt: 0.001)
        XCTAssertGreaterThanOrEqual(next, mid, "no drop to zero on a new hit")
    }

    func testHysteresisKeepsAHoveringSignalOpen() {
        let e = env(0, 0, 1, 0.5)
        var s = EnvelopeState()
        _ = run(&s, e, x: 0.6, seconds: 0.1)
        XCTAssertEqual(run(&s, e, x: 0.46, seconds: 0.1), 1, "just under the trigger still holds")
        XCTAssertLessThan(run(&s, e, x: 0.3, seconds: 0.1), 1, "clearly under it releases")
    }

    func testBendKeepsEndsAndChangesTheMiddle() {
        for c: Float in [-1, -0.5, 0, 0.5, 1] {
            XCTAssertEqual(ModEnvelope.bend(0, c), 0, accuracy: 1e-5)
            XCTAssertEqual(ModEnvelope.bend(1, c), 1, accuracy: 1e-5)
        }
        XCTAssertGreaterThan(ModEnvelope.bend(0.5, 0.8), 0.5, "positive rises early")
        XCTAssertLessThan(ModEnvelope.bend(0.5, -0.8), 0.5, "negative rises late")
    }

    func testEnvelopeDrivesTheRangeAndSaves() throws {
        let route = ModRoute(source: .lowHit, target: .depthAmount, smoothing: 0, top: 0.6, envelope: env(0, 0.2, 0.5, 0.2))
        let m = Modulator()
        m.setRoutes([route])
        let base = ParamSnapshot.defaults(overriding: [.depthAmount: 0])
        var hit = ModInputs()
        hit.bands.transient.x = 1
        XCTAssertEqual(m.apply(to: base, inputs: hit, dt: 0.001)[.depthAmount], 0.6, accuracy: 0.01, "instant attack to To")
        var out: Float = 0
        for _ in 0..<500 { out = m.apply(to: base, inputs: hit, dt: 0.001)[.depthAmount] }
        XCTAssertEqual(out, 0.3, accuracy: 0.01, "sustain 50 % of the range")
        for _ in 0..<300 { out = m.apply(to: base, inputs: ModInputs(), dt: 0.001)[.depthAmount] }
        XCTAssertEqual(out, 0, accuracy: 1e-4, "released back to From")

        let back = try JSONDecoder().decode(ModRoute.self, from: JSONEncoder().encode(route))
        XCTAssertEqual(back, route)
    }

    /// Renders the editor for a look (PVJ_RENDER_DIR=… to keep the PNG).
    @MainActor
    func testEditorRenders() throws {
        let matrix = ModMatrix(defaults: UserDefaults(suiteName: "EnvelopeTests")!)
        matrix.removeAll()
        var e = ModEnvelope()
        e.attackCurve = -0.6
        let route = ModRoute(source: .lowHit, target: .depthAmount, top: 0.6, envelope: e)
        matrix.add(route)
        let view = EnvelopeEditor(route: route).environmentObject(matrix).padding(12).frame(width: 300)
            .background(Color(nsColor: .windowBackgroundColor))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.nsImage)
        XCTAssertGreaterThan(image.size.height, 150)
        if let dir = ProcessInfo.processInfo.environment["PVJ_RENDER_DIR"],
           let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("envelope.png"))
        }
    }
}
