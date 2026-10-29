import Accelerate
import Foundation

/// The band analysis settings for one frame, read from the parameter snapshot. SIMD3 lanes
/// are Low, Mid, High. Times are in seconds.
struct BandSettings {
    var inputGainDB: Float = 0
    var lowMid: Float = 150
    var midHigh: Float = 2000
    var gainDB = SIMD3<Float>(repeating: 0)
    var thresholdDB = SIMD3<Float>(-50, -55, -60)
    var sensitivity = SIMD3<Float>(repeating: 0.5)
    var attack = SIMD3<Float>(0.005, 0.01, 0.005)
    var release = SIMD3<Float>(0.2, 0.25, 0.15)
    var smoothing = SIMD3<Float>(repeating: 0.03)

    init() {}

    init(_ s: ParamSnapshot) {
        inputGainDB = s[.audioGain]
        lowMid = s[.audioEdgeLowMid]
        midHigh = s[.audioEdgeMidHigh]
        for band in AudioBand.allCases {
            let i = band.rawValue
            gainDB[i] = s[band.id(.gain)]
            thresholdDB[i] = s[band.id(.threshold)]
            sensitivity[i] = s[band.id(.sensitivity)]
            attack[i] = s[band.id(.attack)] / 1000
            release[i] = s[band.id(.release)] / 1000
            smoothing[i] = s[band.id(.smoothing)]
        }
    }

    /// dB above the threshold that reach full level: 60 at sensitivity 0, 6 at 1.
    var rangeDB: SIMD3<Float> { 60 - 54 * sensitivity }
}

/// What the bands are doing (Low, Mid, High). These are the modulation sources for M2.3.
struct AudioBands: Sendable, Equatable {
    /// 0…1: above the threshold, scaled by sensitivity, through the envelope and smoothing.
    var level = SIMD3<Float>(repeating: 0)
    /// 1 on a hit (a jump in the band's spectrum), falling to 0 over about a quarter second.
    var transient = SIMD3<Float>(repeating: 0)
    /// The band's loudness in dBFS after input and band gain (a full-scale sine reads 0).
    var decibels = SIMD3<Float>(repeating: -120)
}

/// Hann-windowed FFT (vDSP) every quarter window into three bands, each with an envelope
/// follower and transient (hit) detection. The window is about 43 ms whatever the input:
/// 2048 points at 32 kHz and up, 1024 below (a 16 kHz webcam mic). Runs on the render
/// thread, fed with the samples that arrived since the last frame; buffers are allocated up
/// front (and again only if the input's sample rate crosses 32 kHz).
final class BandAnalyzer {
    static let maxFFTSize = 2048
    static let lowestHz: Float = 20
    static let highestHz: Float = 16_000
    static let transientDecay: Float = 0.12
    static let minHitInterval: Float = 0.08
    /// Hits: how long the flux statistics remember, the smallest energy rise that counts, and
    /// how far above its own noise floor a band must be.
    static let fluxStatsTime: Float = 1
    static let minRiseDB: Float = 1
    static let gateAboveFloorDB: Float = 3
    static let floorRiseDBPerSecond: Float = 3
    /// A hit also needs the band louder than its recent average (this long) by 7 − 4 × Sensitivity dB,
    /// and louder than this (quieter is FFT leakage, not sound).
    static let averageTime: Float = 0.25
    static let silenceDB: Float = -90
    static let maskedBelowLoudestDB: Float = 40
    /// More hops than this in one frame (after a stall) only analyze the newest.
    static let maxHopsPerFrame = 16

    static func fftSize(sampleRate: Float) -> Int { sampleRate < 32_000 ? 1024 : 2048 }

    private let setup: FFTSetup
    private var size = 0
    private var hop: Int { size / 4 }
    private var bins: Int { size / 2 }
    /// Sum of squared bins → amplitude²: zrip's ×2 scale, N/2, and the Hann window's energy
    /// spread (1.5), so a sine of amplitude A reads A (0 dBFS at full scale).
    private var powerScale: Float = 0
    private var window: [Float]
    /// The newest `size` samples live at [0, size); new ones are appended after them.
    private var buffer: [Float]
    private var filled = 0
    private var windowed: [Float]
    private var real: [Float]
    private var imag: [Float]
    private var power: [Float]
    private var previousPower: [Float]

    private var envelope = SIMD3<Float>(repeating: 0)
    private var fluxMean = SIMD3<Float>(repeating: 0)
    private var fluxVariance = SIMD3<Float>(repeating: 0)
    private var armed = SIMD3<Float>(repeating: 1)
    private var floorDB = SIMD3<Float>(repeating: -120)
    private var averageDB = SIMD3<Float>(repeating: -120)
    private var sinceHit = SIMD3<Float>(repeating: 1)
    private var hits = SIMD3<Int32>(repeating: 0)
    private(set) var output = AudioBands()
    /// Called once per hop with an onset value (dB of new sound, weighted toward the low end)
    /// and the hop length in seconds: the tempo tracker's input.
    var onHop: ((Float, Float) -> Void)?

    init() {
        guard let setup = vDSP_create_fftsetup(vDSP_Length(11), FFTRadix(kFFTRadix2)) else {
            fatalError("Couldn't create the FFT setup")
        }
        self.setup = setup
        let n = Self.maxFFTSize
        window = [Float](repeating: 0, count: n)
        buffer = [Float](repeating: 0, count: n + n / 4)
        windowed = [Float](repeating: 0, count: n)
        real = [Float](repeating: 0, count: n / 2)
        imag = [Float](repeating: 0, count: n / 2)
        power = [Float](repeating: 0, count: n / 2)
        previousPower = power
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    /// Transient hits per band since the last call (for stats).
    func takeHits() -> SIMD3<Int32> {
        defer { hits = .zero }
        return hits
    }

    private func configure(size newSize: Int) {
        size = newSize
        vDSP_hann_window(&window, vDSP_Length(size), Int32(vDSP_HANN_DENORM))
        powerScale = 1 / (1.5 * Float(size / 2) * Float(size / 2))
        for i in buffer.indices { buffer[i] = 0 }
        for i in previousPower.indices { previousPower[i] = 0 }
        filled = size
    }

    /// Appends new samples and analyzes every complete hop.
    func process(_ samples: UnsafePointer<Float>, count: Int, sampleRate: Float, settings: BandSettings) {
        guard sampleRate > 0, count > 0 else { return }
        let wanted = Self.fftSize(sampleRate: sampleRate)
        if wanted != size { configure(size: wanted) }
        let keep = min(count, Self.maxHopsPerFrame * hop)
        var src = samples + (count - keep)
        var remaining = keep
        while remaining > 0 {
            let n = min(remaining, size + hop - filled)
            buffer.withUnsafeMutableBufferPointer { buf in
                (buf.baseAddress! + filled).update(from: src, count: n)
            }
            filled += n
            src += n
            remaining -= n
            if filled == size + hop {
                let (size, hop) = (self.size, self.hop)
                buffer.withUnsafeMutableBufferPointer { buf in
                    let base = buf.baseAddress!
                    base.update(from: base + hop, count: size)
                }
                filled = size
                analyze(sampleRate: sampleRate, settings: settings)
            }
        }
    }

    /// Once per rendered frame: smoothing and transient decay. With no input (`live` false),
    /// the envelope falls at the release rate.
    func advanceFrame(dt: Float, settings: BandSettings, live: Bool) {
        if !live { output.decibels = SIMD3(repeating: -120) }
        for i in 0..<3 {
            if !live { envelope[i] *= exp(-dt / max(settings.release[i], 0.001)) }
            let tau = settings.smoothing[i]
            output.level[i] += (envelope[i] - output.level[i]) * (tau > 0.001 ? 1 - exp(-dt / tau) : 1)
        }
        output.transient *= Foundation.exp(-dt / Self.transientDecay)
    }

    private func analyze(sampleRate: Float, settings: BandSettings) {
        let bins = self.bins
        vDSP_vmul(buffer, 1, window, 1, &windowed, 1, vDSP_Length(size))
        let log2n = vDSP_Length(size.trailingZeroBitCount)
        swap(&power, &previousPower)
        real.withUnsafeMutableBufferPointer { re in
            imag.withUnsafeMutableBufferPointer { im in
                var split = DSPSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                windowed.withUnsafeBytes { raw in
                    vDSP_ctoz(raw.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(bins))
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(bins))
            }
        }
        power[0] = 0   // DC (and the packed Nyquist bin)
        var scale = powerScale
        vDSP_vsmul(power, 1, &scale, &power, 1, vDSP_Length(bins))

        let hopTime = Float(hop) / sampleRate
        let binHz = sampleRate / Float(size)
        let top = min(Self.highestHz, sampleRate / 2 - binHz)
        let edges = SIMD4<Float>(Self.lowestHz, min(settings.lowMid, top), min(settings.midHigh, top), top)
        let range = settings.rangeDB
        let statsBlend = 1 - exp(-hopTime / Self.fluxStatsTime)

        // Pass 1: each band's energy now, before, and added by bins that got louder.
        var sum = SIMD3<Float>(repeating: 0)
        var previous = SIMD3<Float>(repeating: 0)
        var rise = SIMD3<Float>(repeating: 0)
        var present = SIMD3<Float>(repeating: 0)
        var binCount = SIMD3<Float>(repeating: 1)
        for i in 0..<3 {
            let k0 = max(1, Int((edges[i] / binHz).rounded(.up)))
            let k1 = min(bins, Int((edges[i + 1] / binHz).rounded(.up)))   // exclusive
            guard k1 > k0 else { continue }
            present[i] = 1
            binCount[i] = Float(k1 - k0)
            for k in k0..<k1 {
                sum[i] += power[k]
                previous[i] += previousPower[k]
                rise[i] += max(0, power[k] - previousPower[k])
            }
        }
        var bandDB = SIMD3<Float>(repeating: -120)
        for i in 0..<3 where present[i] > 0 { bandDB[i] = 10 * log10(sum[i] + 1e-12) }
        let loudest = bandDB.max()

        // Pass 2: level and hits.
        var fluxes = SIMD3<Float>(repeating: 0)
        for i in 0..<3 {
            guard present[i] > 0 else {
                output.decibels[i] = -120
                envelope[i] += (0 - envelope[i]) * (1 - exp(-hopTime / settings.release[i]))
                continue
            }
            let db = bandDB[i] + settings.inputGainDB + settings.gainDB[i]
            output.decibels[i] = db
            let target = min(max((db - settings.thresholdDB[i]) / range[i], 0), 1)
            let tau = target > envelope[i] ? settings.attack[i] : settings.release[i]
            envelope[i] += (target - envelope[i]) * (1 - exp(-hopTime / max(tau, 0.001)))

            // Hits. Flux = how many dB the band's energy grew, counting only bins that rose, so
            // quiet noise bins (which flicker by several dB) barely count. A hit is flux far
            // above its recent spread (how far: Sensitivity) and at least 1 dB, with the band
            // louder than its last quarter second and above its own noise floor. Noise makes
            // flux spikes too, but they don't lift the whole band the way a kick or snare does.
            // A band more than 40 dB under the loudest one is masked (a kick's faint click in
            // the highs isn't a hat). After a hit the band re-arms once flux drops back.
            let flux = 10 * log10((previous[i] + rise[i] + 1e-12) / (previous[i] + 1e-12))
            fluxes[i] = bandDB[i] > Self.silenceDB ? flux : 0
            let k = 3 - 2.25 * settings.sensitivity[i]
            let needed = max(Self.minRiseDB, fluxMean[i] + k * fluxVariance[i].squareRoot())
            // Noise wobbles a band by about 1/√bins, so narrow bands (Low has ~6 bins) need more.
            let jump = 7 - 4 * settings.sensitivity[i] + 6 / binCount[i].squareRoot()
            floorDB[i] = bandDB[i] < floorDB[i] ? bandDB[i] : floorDB[i] + Self.floorRiseDBPerSecond * hopTime
            sinceHit[i] += hopTime
            if flux < needed {
                armed[i] = 1
            } else if armed[i] > 0, sinceHit[i] >= Self.minHitInterval,
                      bandDB[i] > Self.silenceDB, bandDB[i] > loudest - Self.maskedBelowLoudestDB,
                      bandDB[i] > floorDB[i] + Self.gateAboveFloorDB, bandDB[i] > averageDB[i] + jump {
                output.transient[i] = 1
                sinceHit[i] = 0
                armed[i] = 0
                hits[i] &+= 1
            }
            averageDB[i] += (bandDB[i] - averageDB[i]) * (1 - exp(-hopTime / Self.averageTime))
            let delta = flux - fluxMean[i]
            fluxMean[i] += delta * statsBlend
            fluxVariance[i] += (delta * delta - fluxVariance[i]) * statsBlend
        }
        onHop?(0.5 * fluxes.x + 0.3 * fluxes.y + 0.2 * fluxes.z, hopTime)
    }
}
