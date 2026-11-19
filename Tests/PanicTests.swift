import XCTest
@testable import ParticleVJ

/// Panic keys (owner request, 2026-11-08): Freeze, Blackout and the safe preset.
@MainActor
final class PanicTests: XCTestCase {
    private func store() throws -> (PresetStore, ParameterRegistry, UserDefaults) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "PanicTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock {
            try? FileManager.default.removeItem(at: dir)
            defaults.removePersistentDomain(forName: suite)
        }
        let registry = ParameterRegistry()
        return (PresetStore(registry: registry, modMatrix: ModMatrix(defaults: defaults), directory: dir, defaults: defaults), registry, defaults)
    }

    func testFreezeAndBlackoutAreNotPartOfALook() {
        XCTAssertFalse(Preset.isIncluded(.showFreeze))
        XCTAssertFalse(Preset.isIncluded(.flickerBlackout))
    }

    func testGoSafeClearsPanicStatesAndLoadsTheSafePresetAtOnce() throws {
        let (presets, registry, _) = try store()
        registry.set(.particleSize, 7)
        presets.save(as: "Safe")
        registry.set([.particleSize: 2, .showFreeze: 1, .flickerBlackout: 1, .morphTime: 10])
        presets.setSafe("Safe")
        presets.goSafe()
        XCTAssertEqual(registry.value(.showFreeze), 0)
        XCTAssertEqual(registry.value(.flickerBlackout), 0)
        XCTAssertEqual(registry.value(.particleSize), 7)   // instant, despite Morph time 10 s
    }

    func testGoSafeWithoutASafePresetOnlyClearsPanicStates() throws {
        let (presets, registry, _) = try store()
        registry.set([.particleSize: 3, .showFreeze: 1, .flickerBlackout: 1])
        presets.goSafe()
        XCTAssertEqual(registry.value(.showFreeze), 0)
        XCTAssertEqual(registry.value(.flickerBlackout), 0)
        XCTAssertEqual(registry.value(.particleSize), 3)
    }

    func testSafePresetFollowsRenameAndDeleteAndIsRemembered() throws {
        let (presets, registry, defaults) = try store()
        presets.save(as: "A")
        presets.setSafe("A")
        presets.rename("A", to: "B")
        XCTAssertEqual(presets.safe, "B")
        let reopened = PresetStore(registry: registry, modMatrix: ModMatrix(defaults: defaults), directory: presets.directory, defaults: defaults)
        XCTAssertEqual(reopened.safe, "B")
        presets.delete("B")
        XCTAssertNil(presets.safe)
    }
}

/// Presets added outside the app appear in the list by themselves (owner, 2026-11-19).
@MainActor
final class PresetFolderWatchTests: XCTestCase {
    func testAFileDroppedInShowsUp() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "watch." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { try? FileManager.default.removeItem(at: dir); defaults.removePersistentDomain(forName: suite) }
        let registry = ParameterRegistry()
        let store = PresetStore(registry: registry, modMatrix: ModMatrix(defaults: defaults), directory: dir, defaults: defaults)
        store.save(as: "First")
        let copy = dir.appendingPathComponent("Second.json")
        try FileManager.default.copyItem(at: dir.appendingPathComponent("First.json"), to: copy)
        let deadline = Date().addingTimeInterval(3)
        while !store.names.contains("Second"), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertEqual(store.names, ["First", "Second"])
    }
}
