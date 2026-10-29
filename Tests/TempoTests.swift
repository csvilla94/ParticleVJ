import XCTest
@testable import ParticleVJ

final class TempoTests: XCTestCase {
    /// Deterministic white noise in −1…1.
    private final class Noise {
        private var state: UInt32 = 987_654
        func next() -> Float {
            state = state &* 1_664_525 &+ 1_013_904_223
            return Float(state >> 8) / Float(1 << 23) - 1
        }
    }

    /// A simple dance loop: kick on every beat, closed hat on the off-beat, a bass note held
    /// under it, and room noise.
    private func track(bpm: Double, swingHats: Bool = true) -> (Double) -> Float {
        let noise = Noise()
        let beat = 60 / bpm
        return { t in
            let phase = t.truncatingRemainder(dividingBy: beat)
            let kick = 0.6 * sin(2 * .pi * 55 * phase) * exp(-phase * 18)
            let hatPhase = (t + beat / 2).truncatingRemainder(dividingBy: beat)
            let hat = swingHats ? Double(noise.next()) * 0.12 * exp(-hatPhase * 60) : 0
            let bass = 0.08 * sin(2 * .pi * 110 * t)
            return Float(kick + hat + bass) + 0.01 * noise.next()
        }
    }

    /// Runs `seconds` of `signal` through the band analyzer and tempo tracker like the render
    /// loop does (60 fps frames). Returns the tracker and the time at the end.
    private func run(_ signal: (Double) -> Float, seconds: Double, sampleRate: Float = 48_000,
                     settings: TempoSettings = TempoSettings()) -> TempoTracker {
        let analyzer = BandAnalyzer()
        let tempo = TempoTracker()
        analyzer.onHop = { onset, hop in tempo.addOnset(onset, hopTime: hop, settings: settings) }
        let chunk = Int(sampleRate / 60)
        var buf = [Float](repeating: 0, count: chunk)
        var t = 0.0
        for _ in 0..<Int(seconds * 60) {
            for i in 0..<chunk {
                buf[i] = signal(t)
                t += 1 / Double(sampleRate)
            }
            buf.withUnsafeBufferPointer {
                analyzer.process($0.baseAddress!, count: chunk, sampleRate: sampleRate, settings: BandSettings())
            }
            analyzer.advanceFrame(dt: 1 / 60, settings: BandSettings(), live: true)
            tempo.advance(dt: 1 / 60, settings: settings)
        }
        return tempo
    }

    func testFindsCommonDanceTempos() {
        for bpm in [90.0, 120, 124, 128, 140] {
            let tempo = run(track(bpm: bpm), seconds: 12)
            XCTAssertEqual(Double(tempo.state.bpm), bpm, accuracy: 1, "\(bpm) BPM")
            XCTAssertGreaterThan(tempo.state.confidence, 0.2, "\(bpm) BPM confidence")
        }
    }

    func testFoldsIntoTheChosenRange() {
        // Drum & bass at 174 reads as 87 with the default range (80–160)…
        XCTAssertEqual(Double(run(track(bpm: 174), seconds: 12).state.bpm), 87, accuracy: 1)
        // …and as 174 with a range starting at 120.
        var settings = TempoSettings()
        settings.minBPM = 120
        XCTAssertEqual(Double(run(track(bpm: 174), seconds: 12, settings: settings).state.bpm), 174, accuracy: 1.5)
    }

    func testWorksAtTheWebcamSampleRate() {
        XCTAssertEqual(Double(run(track(bpm: 126), seconds: 12, sampleRate: 16_000).state.bpm), 126, accuracy: 1.5)
    }

    func testBeatClockLandsOnTheKicks() {
        let bpm = 128.0
        let tempo = run(track(bpm: bpm), seconds: 14)
        // 14 s at 60 fps ends exactly 14 s in; where are we in the beat, vs where the kicks are?
        let expected = (14.0 / (60 / bpm)).truncatingRemainder(dividingBy: 1)
        var error = (tempo.state.beatPosition - floor(tempo.state.beatPosition)) - expected
        error -= error.rounded()
        // Within ±12 % of a beat (±56 ms at 128): the analysis window adds a little lag.
        XCTAssertEqual(error, 0, accuracy: 0.12, "beat phase error \(error) beats")
    }

    func testNoiseHasNoTempo() {
        let noise = Noise()
        let tempo = run({ _ in 0.1 * noise.next() }, seconds: 10)
        XCTAssertTrue(tempo.state.bpm == 0 || tempo.state.confidence < 0.2,
                      "noise: \(tempo.state.bpm) BPM at confidence \(tempo.state.confidence)")
    }

    func testManualMultiplierAndTap() {
        var settings = TempoSettings()
        settings.manual = true
        settings.manualBPM = 100
        let tempo = TempoTracker()
        for _ in 0..<60 { tempo.advance(dt: 1 / 60, settings: settings) }
        XCTAssertEqual(tempo.state.bpm, 100)
        XCTAssertEqual(tempo.state.beatPosition, 100.0 / 60, accuracy: 1e-3, "one second at 100 BPM")
        // A tap 0.15 s ago puts us 0.25 beats in.
        tempo.alignBeat(secondsAgo: 0.15)
        XCTAssertEqual(tempo.state.beatPosition - floor(tempo.state.beatPosition), 0.25, accuracy: 1e-3)

        var auto = TempoSettings()
        auto.multiplier = 0.5
        let half = run(track(bpm: 128), seconds: 12, settings: auto)
        XCTAssertEqual(Double(half.state.bpm), 64, accuracy: 1, "½× of 128")
    }

    func testSyncedLFOsLockToTheBeatClock() {
        var bank = LFOBank()
        let snap = ParamSnapshot.defaults(overriding: [.lfo1Sync: 1, .lfo1Division: 4, .lfo1Shape: LFOShape.saw.rawValue])
        bank.advance(dt: 1 / 60, snapshot: snap, beatPosition: 6)   // 1.5 bars in: half a cycle
        XCTAssertEqual(bank.cyclePositions[0], 0.5, accuracy: 1e-5)
        XCTAssertEqual(bank.values[0], 0, accuracy: 1e-5, "saw at mid-cycle")
        // Without a tempo it falls back to its rate.
        bank.advance(dt: 1 / 60, snapshot: snap, beatPosition: nil)
        XCTAssertNotEqual(bank.cyclePositions[0], 0.5)
        XCTAssertEqual(ModSource.beat.value(ModInputs(beat: 0.7)), 0.7)
    }
}
