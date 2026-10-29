import Accelerate
import Foundation

/// Input level after `audio.gain`, linear (1 = full scale).
struct AudioLevels: Sendable, Equatable {
    var rms: Float = 0
    var peak: Float = 0

    static func decibels(_ linear: Float) -> Float { 20 * log10(max(linear, 1e-6)) }
    static func linear(decibels: Float) -> Float { pow(10, decibels / 20) }
}

/// Meter ballistics: RMS rises quickly and falls over about a third of a second; the peak
/// holds for a moment, then falls. Pure, so it's tested without audio.
struct MeterBallistics {
    static let rmsAttack: Float = 0.01
    static let rmsRelease: Float = 0.3
    static let peakHold: Float = 0.8
    static let peakFallDBPerSecond: Float = 24

    private(set) var levels = AudioLevels()
    private var peakAge: Float = 0

    /// `rms` / `peak`: this frame's new samples, or nil if none arrived.
    mutating func update(rms: Float?, peak: Float?, dt: Float) {
        let target = rms ?? 0
        let tau = target > levels.rms ? Self.rmsAttack : Self.rmsRelease
        levels.rms += (target - levels.rms) * (1 - exp(-dt / tau))

        if let peak, peak >= levels.peak {
            levels.peak = peak
            peakAge = 0
        } else {
            peakAge += dt
            if peakAge > Self.peakHold {
                levels.peak *= AudioLevels.linear(decibels: -Self.peakFallDBPerSecond * dt)
            }
        }
        if levels.peak < 1e-5 { levels.peak = 0 }
        if levels.rms < 1e-6 { levels.rms = 0 }
    }
}

/// Render thread: reads whatever arrived in the ring since the last frame. Never blocks,
/// never allocates per frame.
final class AudioMeter {
    private let ring: OpaquePointer
    private var readPosition: UInt64
    private var scratch: [Float]
    private var ballistics = MeterBallistics()
    private let analyzer = BandAnalyzer()
    private let tempo = TempoTracker()
    private var tempoSettings = TempoSettings()

    init(ring: OpaquePointer) {
        self.ring = ring
        defer {
            analyzer.onHop = { [tempo, unowned self] onset, hopTime in
                tempo.addOnset(onset, hopTime: hopTime, settings: self.tempoSettings)
            }
        }
        readPosition = PVAudioRingWritten(ring)
        scratch = [Float](repeating: 0, count: Int(PVAudioRingCapacity(ring) / 2))
    }

    var levels: AudioLevels { ballistics.levels }
    var bands: AudioBands { analyzer.output }
    func takeBandHits() -> SIMD3<Int32> { analyzer.takeHits() }
    var tempoState: TempoState { tempo.state }
    /// Tap tempo: a beat happened `secondsAgo`.
    func alignBeat(secondsAgo: Float) { tempo.alignBeat(secondsAgo: secondsAgo) }

    /// Reads new samples, then advances the meter and the bands by `dt` seconds.
    @discardableResult
    func update(dt: Float, settings: BandSettings, tempo tempoSettings: TempoSettings = TempoSettings()) -> AudioLevels {
        let gain = AudioLevels.linear(decibels: settings.inputGainDB)
        let sampleRate = PVAudioRingSampleRate(ring)
        self.tempoSettings = tempoSettings
        defer {
            analyzer.advanceFrame(dt: dt, settings: settings, live: sampleRate > 0)
            tempo.advance(dt: dt, settings: tempoSettings)
        }
        let written = PVAudioRingWritten(ring)
        // Fell behind (or the ring was idle a long time): only the newest half is safe to read.
        let maxRead = UInt64(scratch.count)
        if written &- readPosition > maxRead { readPosition = written - maxRead }
        let count = Int(written - readPosition)
        guard count > 0 else {
            ballistics.update(rms: nil, peak: nil, dt: dt)
            return ballistics.levels
        }
        var rms: Float = 0
        var peak: Float = 0
        scratch.withUnsafeMutableBufferPointer { buf in
            PVAudioRingCopy(ring, readPosition, buf.baseAddress!, UInt32(count))
            vDSP_rmsqv(buf.baseAddress!, 1, &rms, vDSP_Length(count))
            vDSP_maxmgv(buf.baseAddress!, 1, &peak, vDSP_Length(count))
            analyzer.process(buf.baseAddress!, count: count, sampleRate: sampleRate, settings: settings)
        }
        readPosition = written
        ballistics.update(rms: rms * gain, peak: peak * gain, dt: dt)
        return ballistics.levels
    }
}
