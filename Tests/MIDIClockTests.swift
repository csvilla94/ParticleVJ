import CoreMIDI
import XCTest
@testable import ParticleVJ

/// MIDI clock in (owner request, 2026-11-08: the CDJs' tempo via Beat Link Trigger or any sender).
final class MIDIClockTests: XCTestCase {
    private func ticks(_ seconds: Double) -> UInt64 { FrameClock.ticks(seconds: seconds) }

    /// Sends `count` ticks at `bpm`, starting at `start`; returns the time of the last one.
    @discardableResult
    private func send(_ clock: MIDIClock, bpm: Double, count: Int, from start: UInt64) -> UInt64 {
        let spacing = 60 / bpm / 24
        var last = start
        for i in 0..<count {
            last = start + ticks(Double(i) * spacing)
            clock.receive(.tick, at: last)
        }
        return last
    }

    func testParsesRealTimeMessages() {
        XCTAssertEqual(MIDIClock.Event.parse(ump: 0x10F8_0000), .tick)
        XCTAssertEqual(MIDIClock.Event.parse(ump: 0x10FA_0000), .start)
        XCTAssertEqual(MIDIClock.Event.parse(ump: 0x10FB_0000), .continue)
        XCTAssertEqual(MIDIClock.Event.parse(ump: 0x10FC_0000), .stop)
        XCTAssertNil(MIDIClock.Event.parse(ump: 0x20B2_4A7F), "a CC isn't clock")
        XCTAssertNil(MIDIMessage.parse(ump: 0x10F8_0000), "clock isn't a control message")
    }

    func testTempoFromTickSpacing() {
        let clock = MIDIClock()
        send(clock, bpm: 128, count: 96, from: ticks(10))
        XCTAssertEqual(clock.reading()!.bpm, 128, accuracy: 0.05)
        // A tempo change is followed within the two-beat window.
        let t = clock.reading()!.lastTick + ticks(60 / 124.0 / 24)
        send(clock, bpm: 124, count: 60, from: t)
        XCTAssertEqual(clock.reading()!.bpm, 124, accuracy: 0.05)
    }

    func testStartPutsTheNextTickOnBeatZero() {
        let clock = MIDIClock()
        let last = send(clock, bpm: 120, count: 40, from: ticks(5))
        clock.receive(.start, at: last + ticks(0.01))
        clock.receive(.tick, at: last + ticks(60 / 120.0 / 24))
        XCTAssertEqual(clock.reading()!.beats, 0)
        clock.receive(.tick, at: last + ticks(2 * 60 / 120.0 / 24))
        XCTAssertEqual(clock.reading()!.beats, 1 / 24.0, accuracy: 1e-9)
        clock.receive(.stop, at: last + ticks(0.1))
        XCTAssertFalse(clock.reading()!.running)
    }

    func testTrackerFollowsTheClockAndCarriesOnWhenItStops() {
        let clock = MIDIClock()
        let tracker = TempoTracker()
        var settings = TempoSettings()
        settings.midiClock = true
        settings.now = ticks(1)
        tracker.advance(dt: 1 / 60, settings: settings)
        XCTAssertEqual(tracker.state.clock, .waiting)

        clock.receive(.start, at: ticks(2))
        let last = send(clock, bpm: 120, count: 49, from: ticks(2))   // exactly 2 beats
        settings.clock = clock.reading()!
        settings.now = last + ticks(0.25 * 0.5)   // a quarter beat after the last tick
        tracker.advance(dt: 1 / 60, settings: settings)
        XCTAssertEqual(tracker.state.clock, .receiving)
        XCTAssertEqual(tracker.state.bpm, 120, accuracy: 0.05)
        // At most one tick past the last tick: 2 beats + 1/24.
        XCTAssertEqual(tracker.state.beatPosition, 2 + 1 / 24.0, accuracy: 1e-6)

        // Ticks stop: the beat keeps moving at 120.
        settings.now = last + ticks(1)
        let before = tracker.state.beatPosition
        tracker.advance(dt: 0.5, settings: settings)
        XCTAssertEqual(tracker.state.clock, .lost)
        XCTAssertEqual(tracker.state.beatPosition - before, 1, accuracy: 1e-6)
    }

    /// A virtual CoreMIDI device sends real clock; the app's MIDI input hears it.
    @MainActor
    func testVirtualDeviceClock() throws {
        let clock = MIDIClock()
        let registry = ParameterRegistry()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "MIDIClockTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { try? FileManager.default.removeItem(at: dir); defaults.removePersistentDomain(forName: suite) }
        let midi = MIDIController(registry: registry,
                                  presets: PresetStore(registry: registry, modMatrix: ModMatrix(defaults: defaults),
                                                       directory: dir, defaults: defaults),
                                  randomizer: LookRandomizer(registry: registry), clock: clock, defaults: defaults)
        midi.start()

        var client = MIDIClientRef()
        XCTAssertEqual(MIDIClientCreateWithBlock("PVJ clock sender" as CFString, &client, nil), noErr)
        defer { MIDIClientDispose(client) }
        var source = MIDIEndpointRef()
        XCTAssertEqual(MIDISourceCreateWithProtocol(client, "PVJ test clock" as CFString, ._1_0, &source), noErr)
        defer { MIDIEndpointDispose(source) }
        let seen = expectation(description: "device connected")
        var tries = 0
        func waitForDevice() {
            if midi.sources.contains("PVJ test clock") { seen.fulfill(); return }
            tries += 1
            if tries < 50 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: waitForDevice) }
        }
        waitForDevice()
        wait(for: [seen], timeout: 6)

        // Start, then 4 beats at 128 BPM, timestamped like a real sender.
        func post(_ word: UInt32, at time: MIDITimeStamp) {
            var list = MIDIEventList()
            let packet = MIDIEventListInit(&list, ._1_0)
            var w = word
            _ = MIDIEventListAdd(&list, MemoryLayout<MIDIEventList>.size, packet, time, 1, &w)
            MIDIReceivedEventList(source, &list)
        }
        let t0 = FrameClock.now()
        post(0x10FA_0000, at: t0)
        for i in 0..<97 { post(0x10F8_0000, at: t0 + ticks(Double(i) * 60 / 128.0 / 24)) }

        let deadline = Date().addingTimeInterval(3)
        while (clock.reading()?.beats ?? 0) < 4, Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
        let reading = try XCTUnwrap(clock.reading())
        XCTAssertEqual(reading.beats, 4, accuracy: 1e-9)
        XCTAssertEqual(reading.bpm, 128, accuracy: 0.05)
    }
}
