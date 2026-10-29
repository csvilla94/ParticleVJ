import XCTest
@testable import ParticleVJ

@MainActor
final class PresetTests: XCTestCase {
    private var dir: URL!
    private var defaults: UserDefaults!
    private let suite = "ParticleVJTests.presets"

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("PVJPresets-\(UUID().uuidString)")
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
        defaults.removePersistentDomain(forName: suite)
    }

    private func makeStore() -> (ParameterRegistry, ModMatrix, PresetStore) {
        let registry = ParameterRegistry()
        let matrix = ModMatrix(defaults: defaults)
        return (registry, matrix, PresetStore(registry: registry, modMatrix: matrix, directory: dir, defaults: defaults))
    }

    func testSaveAndLoadRestoresLookAndRoutesButNotRigSettings() {
        let (registry, matrix, store) = makeStore()
        registry.set(.cameraYaw, -40)
        registry.set(.colorPalette, 3)
        registry.set(.audioLowThreshold, -30)
        matrix.add(ModRoute(source: .lowHit, target: .depthAmount, depth: 0.4))
        store.save(as: "Haunted")
        XCTAssertEqual(store.names, ["Haunted"])
        XCTAssertFalse(store.isModified)

        registry.resetAll()
        matrix.removeAll()
        registry.set(.outputResolution, OutputResolution.hd1080.rawValue)
        XCTAssertTrue(store.isModified)

        store.load("Haunted")
        XCTAssertEqual(registry.value(.cameraYaw), -40)
        XCTAssertEqual(registry.value(.colorPalette), 3)
        XCTAssertEqual(registry.value(.audioLowThreshold), -30)
        XCTAssertEqual(matrix.routes.map(\.target), [.depthAmount])
        XCTAssertEqual(matrix.routes.first?.depth, 0.4)
        XCTAssertEqual(registry.value(.outputResolution), OutputResolution.hd1080.rawValue, "rig settings stay")
        XCTAssertFalse(store.isModified)
    }

    func testLoadIsOneSnapshotUpdate() {
        let (registry, _, store) = makeStore()
        registry.set(.cameraYaw, 10)
        registry.set(.cameraPitch, 20)
        store.save(as: "A")
        registry.resetAll()
        let before = registry.snapshotBox.get().version
        store.load("A")
        XCTAssertEqual(registry.snapshotBox.get().version, before + 1, "the render thread sees the whole preset at once")
    }

    func testOlderPresetWithoutAParameterUsesItsDefault() throws {
        let (registry, _, store) = makeStore()
        store.save(as: "Old")
        // Simulate a preset saved before camera.lfoDepth existed.
        let url = dir.appendingPathComponent("Old.json")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var params = try XCTUnwrap(json["parameters"] as? [String: Any])
        params.removeValue(forKey: ParamID.cameraLFODepth.rawValue)
        params["some.removedParameter"] = 5
        json["parameters"] = params
        try JSONSerialization.data(withJSONObject: json).write(to: url)

        registry.set(.cameraLFODepth, 9)
        store.load("Old")
        XCTAssertEqual(registry.value(.cameraLFODepth), ParameterRegistry.definition(.cameraLFODepth).defaultValue)
        XCTAssertNil(store.lastError)
    }

    func testRenameStepAndRememberCurrent() {
        let (_, _, store) = makeStore()
        store.save(as: "B")
        store.save(as: "A")
        store.save(as: "C")
        XCTAssertEqual(store.names, ["A", "B", "C"])
        store.step(1)
        XCTAssertEqual(store.current, "A", "wraps from C to A")
        store.step(-1)
        XCTAssertEqual(store.current, "C")
        store.rename("C", to: "Graveyard")
        XCTAssertEqual(store.names, ["A", "B", "Graveyard"])
        XCTAssertEqual(store.current, "Graveyard")

        let (_, _, reopened) = makeStore()
        XCTAssertEqual(reopened.current, "Graveyard", "remembered, not auto-applied")
    }

    func testNamesAreFileSafe() {
        XCTAssertEqual(PresetStore.cleanName("  Blood/Moon: v2 "), "Blood-Moon- v2")
        XCTAssertEqual(PresetStore.cleanName("..hidden"), "hidden")
        XCTAssertEqual(PresetStore.cleanName("   "), "")
    }

    func testRigAndTestParametersAreExcluded() {
        for id in [ParamID.outputTargetFPS, .outputResolution, .outputCustomWidth, .outputCustomHeight,
                   .outputAlpha, .testHueSpeed, .testPattern] {
            XCTAssertFalse(Preset.isIncluded(id), id.rawValue)
        }
        for id in [ParamID.outputMode, .outputFit, .depthSource, .cameraLFORate, .audioGain, .particleCount] {
            XCTAssertTrue(Preset.isIncluded(id), id.rawValue)
        }
    }
}
