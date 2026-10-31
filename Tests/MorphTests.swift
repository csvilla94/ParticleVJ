import XCTest
@testable import ParticleVJ

/// Preset morphing (M4.1).
final class MorphTests: XCTestCase {
    func testContinuousBlendDiscreteSwitchHalfwayRigFollowsTarget() {
        let a = ParamSnapshot.defaults(overriding: [.cameraYaw: -40, .colorPalette: 1, .particleCount: 200_000,
                                                    .outputResolution: OutputResolution.hd1080.rawValue])
        let b = ParamSnapshot.defaults(overriding: [.cameraYaw: 40, .colorPalette: 3, .particleCount: 1_000_000,
                                                    .outputResolution: OutputResolution.uhd4K.rawValue])
        let quarter = Morph.blend(from: a, to: b, t: 0.25)
        XCTAssertEqual(quarter[.cameraYaw], -20, accuracy: 1e-4)
        XCTAssertEqual(quarter[.colorPalette], 1, "menus hold until halfway")
        XCTAssertEqual(quarter[.particleCount], 200_000, "count holds (a new count re-seeds the particles)")
        XCTAssertEqual(quarter[.outputResolution], OutputResolution.uhd4K.rawValue, "rig settings aren't morphed")
        let late = Morph.blend(from: a, to: b, t: 0.75)
        XCTAssertEqual(late[.colorPalette], 3)
        XCTAssertEqual(late[.particleCount], 1_000_000)
        XCTAssertEqual(Morph.blend(from: a, to: b, t: 1)[.cameraYaw], 40, accuracy: 1e-4)
    }

    func testHueTakesTheShortWayRound() {
        let a = ParamSnapshot.defaults(overriding: [.backgroundHue: 350])
        let b = ParamSnapshot.defaults(overriding: [.backgroundHue: 10])
        XCTAssertEqual(Morph.blend(from: a, to: b, t: 0.5)[.backgroundHue], 0, accuracy: 1e-3)
        XCTAssertEqual(Morph.blend(from: b, to: a, t: 0.25)[.backgroundHue], 5, accuracy: 1e-3)
    }

    func testEaseAndDuration() {
        XCTAssertEqual(Morph.ease(0), 0)
        XCTAssertEqual(Morph.ease(1), 1)
        XCTAssertEqual(Morph.ease(0.5), 0.5, accuracy: 1e-6)
        XCTAssertLessThan(Morph.ease(0.1), 0.1, "starts gently")
        let bar = MorphSpec(id: 1, seconds: 3, beats: 4)
        XCTAssertEqual(bar.duration(bpm: 120), 2, accuracy: 1e-9)
        XCTAssertEqual(bar.duration(bpm: 0), 3, "no tempo: seconds")
    }

    @MainActor
    func testRegistryCarriesTheLatestMorphOnLaterSnapshots() {
        let registry = ParameterRegistry()
        XCTAssertNil(registry.snapshotBox.get().morph)
        registry.set([.cameraYaw: 30], morphSeconds: 2)
        let first = registry.snapshotBox.get().morph
        XCTAssertEqual(first?.seconds, 2)
        registry.set(.particleSize, 4)   // a slider moved right after the load
        XCTAssertEqual(registry.snapshotBox.get().morph, first, "the request survives later publishes")
        registry.set([.cameraYaw: 0])
        XCTAssertEqual(registry.snapshotBox.get().morph?.id, first?.id, "an instant set doesn't start a new morph")
        registry.set([.cameraYaw: 10], morphSeconds: 1)
        XCTAssertEqual(registry.snapshotBox.get().morph?.id, (first?.id ?? 0) + 1)
    }

    func testMorphSettingsArentPartOfAPreset() {
        XCTAssertFalse(Preset.isIncluded(.morphTime))
        XCTAssertFalse(Preset.isIncluded(.morphSync))
        XCTAssertTrue(Preset.isIncluded(.cameraYaw))
    }
}
