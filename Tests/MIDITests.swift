import CoreMIDI
import XCTest
@testable import ParticleVJ

/// MIDI learn (M4.3).
@MainActor
final class MIDITests: XCTestCase {
    private var dir: URL!
    private var defaults: UserDefaults!
    private let suite = "ParticleVJTests.midi"

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("PVJMIDI-\(UUID().uuidString)")
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
        defaults.removePersistentDomain(forName: suite)
    }

    private func make() -> (ParameterRegistry, PresetStore, MIDIController) {
        let registry = ParameterRegistry()
        let presets = PresetStore(registry: registry, modMatrix: ModMatrix(defaults: defaults), directory: dir, defaults: defaults)
        let midi = MIDIController(registry: registry, presets: presets, randomizer: LookRandomizer(registry: registry),
                                  defaults: defaults)
        return (registry, presets, midi)
    }

    private func cc(_ number: UInt8, _ value: UInt8, channel: UInt8 = 0) -> MIDIMessage {
        MIDIMessage(kind: .cc, channel: channel, number: number, value: value)
    }

    func testParsesUMPChannelVoiceMessages() {
        XCTAssertEqual(MIDIMessage.parse(ump: 0x20B1_157F), MIDIMessage(kind: .cc, channel: 1, number: 0x15, value: 127))
        XCTAssertEqual(MIDIMessage.parse(ump: 0x2090_3C64)?.kind, .noteOn)
        XCTAssertEqual(MIDIMessage.parse(ump: 0x2090_3C00)?.kind, .noteOff, "note-on velocity 0 is a release")
        XCTAssertEqual(MIDIMessage.parse(ump: 0x2080_3C40)?.kind, .noteOff)
        XCTAssertNil(MIDIMessage.parse(ump: 0x20E0_0040), "pitch bend is ignored")
        XCTAssertNil(MIDIMessage.parse(ump: 0x40B0_1500), "MIDI 2.0 words are ignored")
    }

    func testControlValuesSpreadOverTheRange() {
        let yaw = ParameterRegistry.definition(.cameraYaw)
        XCTAssertEqual(MIDIValue.parameterValue(0, for: yaw), yaw.range.lowerBound)
        XCTAssertEqual(MIDIValue.parameterValue(127, for: yaw), yaw.range.upperBound)
        let cloud = ParameterRegistry.definition(.cloudEnabled)
        XCTAssertEqual(MIDIValue.parameterValue(63, for: cloud), 0)
        XCTAssertEqual(MIDIValue.parameterValue(64, for: cloud), 1)
        let shape = ParameterRegistry.definition(.particleShape)
        XCTAssertEqual(MIDIValue.parameterValue(0, for: shape), Float(SpriteShapeRound.rawValue))
        XCTAssertEqual(MIDIValue.parameterValue(127, for: shape), Float(SpriteShapeCube.rawValue))
        let count = ParameterRegistry.definition(.particleCount)
        XCTAssertEqual(MIDIValue.parameterValue(127, for: count), count.range.upperBound)
        XCTAssertLessThan(MIDIValue.parameterValue(64, for: count), 400_000, "log-spaced like the slider")
    }

    func testLearnThenTheKnobDrivesTheParameterAndIsRemembered() {
        let (registry, presets, midi) = make()
        midi.startLearning(.parameter(.cameraYaw))
        midi.handle([cc(21, 10)])
        XCTAssertNil(midi.learning)
        XCTAssertEqual(midi.mappings.map(\.control), [MIDIControl(kind: .cc, channel: 0, number: 21)])
        XCTAssertEqual(registry.value(.cameraYaw), ParameterRegistry.definition(.cameraYaw).defaultValue,
                       "the learning move itself doesn't change the value")
        midi.handle([cc(21, 0), cc(21, 127)])
        XCTAssertEqual(registry.value(.cameraYaw), ParameterRegistry.definition(.cameraYaw).range.upperBound)
        midi.handle([cc(21, 127, channel: 3)])   // another channel: a different control
        XCTAssertEqual(registry.value(.cameraYaw), ParameterRegistry.definition(.cameraYaw).range.upperBound)

        // Saved on this Mac.
        let again = MIDIController(registry: registry, presets: presets, randomizer: LookRandomizer(registry: registry),
                                   defaults: defaults)
        XCTAssertEqual(again.mappings, midi.mappings)

        // Re-learning the same knob for something else replaces the old mapping.
        midi.startLearning(.parameter(.bloomAmount))
        midi.handle([cc(21, 5)])
        XCTAssertEqual(midi.mappings.map(\.target), [.parameter(.bloomAmount)])
    }

    func testPadsFlipSwitchesAndRecallPresets() {
        let (registry, presets, midi) = make()
        registry.set(.cameraYaw, 33)
        presets.save(as: "Look A")
        registry.set(.cameraYaw, -10)
        presets.save(as: "Look B")

        midi.startLearning(.parameter(.cloudEnabled))
        midi.handle([MIDIMessage(kind: .noteOn, channel: 9, number: 36, value: 100)])
        midi.startLearning(.preset("Look A"))
        midi.handle([MIDIMessage(kind: .noteOff, channel: 9, number: 37, value: 0),   // a release doesn't learn
                     MIDIMessage(kind: .noteOn, channel: 9, number: 37, value: 100)])
        XCTAssertEqual(midi.mappings.count, 2)

        let pad36 = MIDIMessage(kind: .noteOn, channel: 9, number: 36, value: 90)
        midi.handle([pad36])
        XCTAssertEqual(registry.value(.cloudEnabled), 1)
        midi.handle([MIDIMessage(kind: .noteOff, channel: 9, number: 36, value: 0), pad36])
        XCTAssertEqual(registry.value(.cloudEnabled), 0, "each press flips it")

        registry.set(.morphTime, 0)
        midi.handle([MIDIMessage(kind: .noteOn, channel: 9, number: 37, value: 100)])
        XCTAssertEqual(presets.current, "Look A")
        XCTAssertEqual(registry.value(.cameraYaw), 33)
    }

    /// End to end through CoreMIDI: a virtual device sends a CC and the mapped value changes.
    func testVirtualDeviceDrivesAMappedControl() throws {
        let (registry, _, midi) = make()
        midi.startLearning(.parameter(.cameraPitch))
        midi.handle([cc(74, 0, channel: 2)])
        midi.start()
        XCTAssertTrue(midi.available)

        var client = MIDIClientRef()
        XCTAssertEqual(MIDIClientCreateWithBlock("PVJ test sender" as CFString, &client, nil), noErr)
        defer { MIDIClientDispose(client) }
        var source = MIDIEndpointRef()
        XCTAssertEqual(MIDISourceCreateWithProtocol(client, "PVJ test device" as CFString, ._1_0, &source), noErr)
        defer { MIDIEndpointDispose(source) }

        // Wait for the controller to see the new device, then send CC 74 = 127 on channel 3.
        let seen = expectation(description: "device connected")
        var tries = 0
        func waitForDevice() {
            if midi.sources.contains("PVJ test device") { seen.fulfill(); return }
            tries += 1
            if tries < 50 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: waitForDevice) }
        }
        waitForDevice()
        wait(for: [seen], timeout: 6)

        var list = MIDIEventList()
        let packet = MIDIEventListInit(&list, ._1_0)
        var word: UInt32 = 0x20B2_4A7F
        _ = MIDIEventListAdd(&list, MemoryLayout<MIDIEventList>.size, packet, 0, 1, &word)
        XCTAssertEqual(MIDIReceivedEventList(source, &list), noErr)

        let applied = expectation(description: "value applied")
        var polls = 0
        func poll() {
            if registry.value(.cameraPitch) == ParameterRegistry.definition(.cameraPitch).range.upperBound { applied.fulfill(); return }
            polls += 1
            if polls < 100 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.02, execute: poll) }
        }
        poll()
        wait(for: [applied], timeout: 4)
    }
}
