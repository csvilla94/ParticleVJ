import CoreAudio
import XCTest
@testable import ParticleVJ

final class AudioTests: XCTestCase {
    func testRingDownmixesInterleavedAndSeparateBuffers() {
        let ring = PVAudioRingCreate(1000)!
        defer { PVAudioRingDestroy(ring) }
        XCTAssertEqual(PVAudioRingCapacity(ring), 1024)

        // One interleaved stereo buffer: L = 1, R = 0 → 0.5.
        var stereo: [Float] = [1, 0, 1, 0, 1, 0]
        stereo.withUnsafeMutableBytes { bytes in
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                mNumberChannels: 2, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress))
            PVAudioRingWriteDownmix(ring, &list)
        }
        XCTAssertEqual(PVAudioRingWritten(ring), 3)

        // Two mono buffers (non-interleaved): 0.2 and 0.6 → 0.4.
        var a: [Float] = [0.2, 0.2]
        var b: [Float] = [0.6, 0.6]
        let raw = AudioBufferList.allocate(maximumBuffers: 2)
        defer { free(raw.unsafeMutablePointer) }
        a.withUnsafeMutableBytes { ab in
            b.withUnsafeMutableBytes { bb in
                raw[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(ab.count), mData: ab.baseAddress)
                raw[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(bb.count), mData: bb.baseAddress)
                PVAudioRingWriteDownmix(ring, raw.unsafePointer)
            }
        }
        var out = [Float](repeating: -1, count: 5)
        PVAudioRingCopy(ring, 0, &out, 5)
        XCTAssertEqual(out[0...2], [0.5, 0.5, 0.5])
        XCTAssertEqual(out[3], 0.4, accuracy: 1e-6)
        XCTAssertEqual(out[4], 0.4, accuracy: 1e-6)
    }

    func testRingWrapsAround() {
        let ring = PVAudioRingCreate(1024)!
        defer { PVAudioRingDestroy(ring) }
        let samples = (0..<1500).map { Float($0) }
        PVAudioRingWriteMono(ring, samples, UInt32(samples.count))
        var out = [Float](repeating: 0, count: 10)
        PVAudioRingCopy(ring, 1490, &out, 10)
        XCTAssertEqual(out, Array(samples[1490...]))
        PVAudioRingSetSampleRate(ring, 48_000)
        XCTAssertEqual(PVAudioRingSampleRate(ring), 48_000)
    }

    func testMeterReadsNewSamplesAndAppliesGain() {
        let ring = PVAudioRingCreate(65_536)!
        defer { PVAudioRingDestroy(ring) }
        let meter = AudioMeter(ring: ring)
        // Full-scale square wave: RMS 1, peak 1. With −6 dB gain both are ~0.5.
        let square = (0..<4800).map { $0 % 2 == 0 ? Float(1) : -1 }
        PVAudioRingWriteMono(ring, square, UInt32(square.count))
        var settings = BandSettings()
        settings.inputGainDB = -6
        var levels = AudioLevels()
        for _ in 0..<60 {
            levels = meter.update(dt: 1 / 60, settings: settings)
            PVAudioRingWriteMono(ring, square, 800)
        }
        XCTAssertEqual(levels.rms, 0.501, accuracy: 0.01)
        XCTAssertEqual(levels.peak, 0.501, accuracy: 0.01)
    }

    func testMeterSkipsAheadWhenFarBehind() {
        let ring = PVAudioRingCreate(4096)!
        defer { PVAudioRingDestroy(ring) }
        let meter = AudioMeter(ring: ring)
        // Old loud samples followed by more than half a ring of silence: only silence is read.
        PVAudioRingWriteMono(ring, [Float](repeating: 1, count: 1000), 1000)
        PVAudioRingWriteMono(ring, [Float](repeating: 0, count: 3000), 3000)
        let levels = meter.update(dt: 1 / 60, settings: BandSettings())
        XCTAssertEqual(levels.peak, 0)
    }

    func testBallisticsAttackFastReleaseSlowPeakHolds() {
        var m = MeterBallistics()
        m.update(rms: 1, peak: 1, dt: 0.05)
        XCTAssertGreaterThan(m.levels.rms, 0.99, "10 ms attack reaches full level within a frame or so")
        // Silence: after 0.3 s, RMS falls to about 1/e; the peak still holds.
        for _ in 0..<18 { m.update(rms: nil, peak: nil, dt: 1 / 60) }
        XCTAssertEqual(m.levels.rms, exp(-1), accuracy: 0.02)
        XCTAssertEqual(m.levels.peak, 1)
        // Past the hold the peak falls 24 dB/s.
        for _ in 0..<60 { m.update(rms: 0, peak: 0, dt: 1 / 60) }
        XCTAssertLessThan(m.levels.peak, 1)
        XCTAssertEqual(AudioLevels.decibels(m.levels.peak), -24 * (1.3 - 0.8), accuracy: 1)
    }

    func testDecibelConversionAndChoiceStorage() {
        XCTAssertEqual(AudioLevels.decibels(1), 0)
        XCTAssertEqual(AudioLevels.decibels(0.5), -6.02, accuracy: 0.01)
        XCTAssertEqual(AudioLevels.linear(decibels: 20), 10, accuracy: 1e-4)
        for choice in [AudioSourceChoice.none, .systemAudio, .device(uid: "BlackHole16ch_UID")] {
            XCTAssertEqual(AudioSourceChoice(storageValue: choice.storageValue), choice)
        }
        XCTAssertEqual(AudioSourceChoice(storageValue: "garbage"), .none)
    }
}
