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

/// 2048-point Hann FFT every 512 samples (vDSP) into three bands, each with an envelope
/// follower and spectral-flux transient detection. Runs on the render thread, fed with the
/// samples that arrived since the last frame; every buffer is allocated up front.
final class BandAnalyzer {
    static let fftSize = 2048
    static let hop = 512
    static let lowestHz: Float = 20
    static let highestHz: Float = 16_000
    /// Bins quieter than this don't count toward transients (noise floor flicker).
    static let fluxFloorDB: Float = -90
    static let transientDecay: Float = 0.12
    static let fluxAverageTime: Float = 0.5
    static let minHitInterval: Float = 0.08
    /// More hops than this in one frame (after a stall) only analyze the newest.
    static let maxHopsPerFrame = 16

    private static let log2n = vDSP_Length(11)
    private static let bins = fftSize / 2
    /// Sum of squared bins → amplitude²: zrip's ×2 scale, N/2, and the Hann window's energy
    /// spread (1.5), so a sine of amplitude A reads A (0 dBFS at full scale).
    private static let powerScale: Float = 1 / (1.5 * Float(fftSize / 2) * Float(fftSize / 2))

    private let setup: FFTSetup
    private var window: [Float]
    /// The newest fftSize samples live at [0, fftSize); new ones are appended after them.
    private var buffer: [Float]
    private var filled = BandAnalyzer.fftSize
    private var windowed: [Float]
    private var real: [Float]
    private var imag: [Float]
    private var power: [Float]
    private var binDB: [Float]
    private var previousBinDB: [Float]

    private var envelope = SIMD3<Float>(repeating: 0)
    private var fluxAverage = SIMD3<Float>(repeating: 0)
    private var sinceHit = SIMD3<Float>(repeating: 1)
    private var hits = SIMD3<Int32>(repeating: 0)
    private(set) var output = AudioBands()

    init() {
        guard let setup = vDSP_create_fftsetup(Self.log2n, FFTRadix(kFFTRadix2)) else {
            fatalError("Couldn't create the FFT setup")
        }
        self.setup = setup
        window = [Float](repeating: 0, count: Self.fftSize)
        vDSP_hann_window(&window, vDSP_Length(Self.fftSize), Int32(vDSP_HANN_DENORM))
        buffer = [Float](repeating: 0, count: Self.fftSize + Self.hop)
        windowed = [Float](repeating: 0, count: Self.fftSize)
        real = [Float](repeating: 0, count: Self.bins)
        imag = [Float](repeating: 0, count: Self.bins)
        power = [Float](repeating: 0, count: Self.bins)
        binDB = [Float](repeating: Self.fluxFloorDB, count: Self.bins)
        previousBinDB = binDB
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    /// Transient hits per band since the last call (for stats).
    func takeHits() -> SIMD3<Int32> {
        defer { hits = .zero }
        return hits
    }

    /// Appends new samples and analyzes every complete hop.
    func process(_ samples: UnsafePointer<Float>, count: Int, sampleRate: Float, settings: BandSettings) {
        guard sampleRate > 0, count > 0 else { return }
        let keep = min(count, Self.maxHopsPerFrame * Self.hop)
        var src = samples + (count - keep)
        var remaining = keep
        while remaining > 0 {
            let n = min(remaining, Self.fftSize + Self.hop - filled)
            buffer.withUnsafeMutableBufferPointer { buf in
                (buf.baseAddress! + filled).update(from: src, count: n)
            }
            filled += n
            src += n
            remaining -= n
            if filled == Self.fftSize + Self.hop {
                buffer.withUnsafeMutableBufferPointer { buf in
                    let base = buf.baseAddress!
                    base.update(from: base + Self.hop, count: Self.fftSize)
                }
                filled = Self.fftSize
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
        let n = vDSP_Length(Self.fftSize)
        vDSP_vmul(buffer, 1, window, 1, &windowed, 1, n)
        real.withUnsafeMutableBufferPointer { re in
            imag.withUnsafeMutableBufferPointer { im in
                var split = DSPSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                windowed.withUnsafeBytes { raw in
                    vDSP_ctoz(raw.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(Self.bins))
                }
                vDSP_fft_zrip(setup, &split, 1, Self.log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(Self.bins))
            }
        }
        power[0] = 0   // DC (and the packed Nyquist bin)
        var scale = Self.powerScale
        vDSP_vsmul(power, 1, &scale, &power, 1, vDSP_Length(Self.bins))

        swap(&binDB, &previousBinDB)
        var floorPower: Float = 1e-12
        vDSP_vsadd(power, 1, &floorPower, &binDB, 1, vDSP_Length(Self.bins))
        var one: Float = 1
        vDSP_vdbcon(binDB, 1, &one, &binDB, 1, vDSP_Length(Self.bins), 0)

        let hopTime = Float(Self.hop) / sampleRate
        let binHz = sampleRate / Float(Self.fftSize)
        let top = min(Self.highestHz, sampleRate / 2 - binHz)
        let edges = SIMD4<Float>(Self.lowestHz, min(settings.lowMid, top), min(settings.midHigh, top), top)
        let range = settings.rangeDB
        for i in 0..<3 {
            let k0 = max(1, Int((edges[i] / binHz).rounded(.up)))
            let k1 = min(Self.bins, Int((edges[i + 1] / binHz).rounded(.up)))   // exclusive
            guard k1 > k0 else {
                output.decibels[i] = -120
                envelope[i] += (0 - envelope[i]) * (1 - exp(-hopTime / settings.release[i]))
                continue
            }
            var sum: Float = 0
            power.withUnsafeBufferPointer { vDSP_sve($0.baseAddress! + k0, 1, &sum, vDSP_Length(k1 - k0)) }
            let db = 10 * log10(sum + 1e-12) + settings.inputGainDB + settings.gainDB[i]
            output.decibels[i] = db
            let target = min(max((db - settings.thresholdDB[i]) / range[i], 0), 1)
            let tau = target > envelope[i] ? settings.attack[i] : settings.release[i]
            envelope[i] += (target - envelope[i]) * (1 - exp(-hopTime / max(tau, 0.001)))

            // Spectral flux: average rise in dB across the band's bins since the last hop.
            var rise: Float = 0
            for k in k0..<k1 {
                rise += max(0, max(binDB[k], Self.fluxFloorDB) - max(previousBinDB[k], Self.fluxFloorDB))
            }
            let flux = rise / Float(k1 - k0)
            // A hit is flux well above its recent average (how far: sensitivity), while the
            // band is above its threshold, at most every 80 ms.
            let needed = fluxAverage[i] * (1 + 3 * (1 - settings.sensitivity[i])) + 0.5
            sinceHit[i] += hopTime
            if flux > needed, target > 0, sinceHit[i] >= Self.minHitInterval {
                output.transient[i] = 1
                sinceHit[i] = 0
                hits[i] &+= 1
            }
            fluxAverage[i] += (flux - fluxAverage[i]) * (1 - exp(-hopTime / Self.fluxAverageTime))
        }
    }
}
