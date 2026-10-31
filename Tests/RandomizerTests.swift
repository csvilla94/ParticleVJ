import XCTest
@testable import ParticleVJ

/// Randomizer (M4.2).
final class RandomizerTests: XCTestCase {
    private struct SplitMix: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    func testValuesStayInsideTheirRulesAndLeaveEverythingElseAlone() {
        var rng = SplitMix(state: 1)
        for _ in 0..<50 {
            let v = Randomizer.values(using: &rng)
            XCTAssertEqual(Set(v.keys), Set(Randomizer.rules.keys))
            for (id, value) in v {
                let p = ParameterRegistry.definition(id)
                XCTAssertTrue(p.range.contains(value), "\(id) \(value)")
                switch Randomizer.rules[id]! {
                case .range(let r): XCTAssertTrue(r.contains(value), "\(id) \(value) outside \(r)")
                case .chance(_, let r): XCTAssertTrue(r.contains(value) || value == p.defaultValue, "\(id) \(value)")
                default: break
                }
            }
        }
        for id in [ParamID.particleCount, .particleOpacity, .flickerBlackout, .outputResolution, .outputTargetFPS,
                   .audioGain, .depthSource, .layersEnabled, .morphTime, .cameraTurntable] {
            XCTAssertNil(Randomizer.rules[id], "\(id) must never be randomized")
        }
    }

    func testTenPressesGiveTenDifferentLooks() {
        var rng = SplitMix(state: 42)
        let looks = (0..<10).map { _ in Randomizer.values(using: &rng) }
        for i in looks.indices {
            for j in looks.indices where j > i {
                XCTAssertNotEqual(looks[i][.cameraYaw], looks[j][.cameraYaw])
            }
        }
        // Effects come and go: some looks have bloom, some don't.
        let bloomOn = looks.filter { ($0[.bloomAmount] ?? 0) > 0 }.count
        XCTAssertTrue((1..<10).contains(bloomOn), "bloom on in \(bloomOn) of 10")
    }

    func testRandomizingOneBoxTurnsItsEffectOn() {
        var rng = SplitMix(state: 7)
        for _ in 0..<20 {
            let v = Randomizer.values(for: [.bloomAmount, .bloomThreshold, .bloomRadius], forceOn: true, using: &rng)
            XCTAssertEqual(Set(v.keys), [.bloomAmount, .bloomThreshold, .bloomRadius])
            XCTAssertGreaterThan(v[.bloomAmount]!, 0)
            XCTAssertEqual(Randomizer.values(for: [.flickerEnabled], forceOn: true, using: &rng)[.flickerEnabled], 1)
        }
        XCTAssertTrue(Randomizer.values(for: [.particleCount], using: &rng).isEmpty)
    }

    @MainActor
    func testUndoRestoresThePreviousLook() {
        let registry = ParameterRegistry()
        let randomizer = LookRandomizer(registry: registry)
        registry.set(.cameraYaw, 12)
        XCTAssertFalse(randomizer.canUndo)
        randomizer.randomize()
        XCTAssertTrue(randomizer.canUndo)
        randomizer.randomize([.bloomAmount, .bloomThreshold])
        randomizer.undo()
        XCTAssertTrue(randomizer.canUndo)
        let afterFirst = registry.value(.cameraYaw)
        randomizer.undo()
        XCTAssertEqual(registry.value(.cameraYaw), 12)
        XCTAssertFalse(randomizer.canUndo)
        _ = afterFirst
    }
}
