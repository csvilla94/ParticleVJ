import Foundation

/// Tempo settings for one frame, from the parameter snapshot.
struct TempoSettings {
    var manual = false
    /// Follow MIDI beat clock (owner request, 2026-11-08: the CDJs' tempo).
    var midiClock = false
    /// The clock's latest reading and this frame's FrameClock time (set by the render loop).
    var clock = MIDIClock.Reading()
    var now: UInt64 = 0
    var manualBPM: Float = 120
    /// ½×, 1×, 2× on the detected tempo (fixes half / double-time guesses).
    var multiplier: Float = 1
    /// Detected tempos are folded into [minBPM, 2 × minBPM).
    var minBPM: Float = 80

    init() {}

    init(_ s: ParamSnapshot) {
        manual = s[.tempoMode] == TempoMode.manual.rawValue
        midiClock = s[.tempoMode] == TempoMode.midiClock.rawValue
        manualBPM = s[.tempoManualBPM]
        multiplier = s[.tempoMultiplier]
        minBPM = s[.tempoMinBPM]
    }
}

/// Values of `tempo.mode`.
enum TempoMode: Float {
    case auto = 0
    case manual = 1
    case midiClock = 2
}

/// Whether MIDI clock is arriving (Mode → MIDI clock only).
enum ClockStatus: Sendable, Equatable {
    case off            // another tempo mode
    case waiting        // no clock yet
    case receiving
    case stopped        // a Stop message; the beat keeps going at the last tempo
    case lost           // ticks stopped arriving; the beat keeps going at the last tempo
}

/// What the tempo is doing, for the UI and for modulation.
struct TempoState: Sendable, Equatable {
    /// The tempo in use (0 until one is known).
    var bpm: Float = 0
    /// How clearly the music repeats at that tempo, 0…1 (auto mode).
    var confidence: Float = 0
    /// Beats since start, continuous: the fraction is where we are in the beat.
    var beatPosition: Double = 0
    /// 1 on each beat, falling to 0 over about a tenth of a second.
    var beatPulse: Float = 0
    /// MIDI clock: is it arriving.
    var clock = ClockStatus.off
}

/// Finds the tempo and the beat grid of whatever is playing (owner request, 2026-10-29).
///
/// The band analyzer hands it one onset value per FFT hop (how much new sound just started,
/// weighted toward kick and bass). About every half second it autocorrelates the last ~6 s of
/// that signal, picks the strongest period between 50 and 220 BPM (weighted toward ~120,
/// boosted when twice the period also repeats), and folds it into the chosen range. Changes are
/// confirmed over three estimates so the tempo doesn't flicker. It then finds where the beats
/// fall (a comb over the onsets) and nudges a smooth beat clock toward them, so LFOs locked to
/// the beat don't jump. Render thread only; nothing is allocated after init.
final class TempoTracker {
    static let historySeconds: Float = 6
    static let minimumSeconds: Float = 3
    static let estimateEvery: Float = 0.5
    static let pulseDecay: Float = 0.1
    static let searchBPM: ClosedRange<Float> = 50...220

    private var onsets: [Float]
    private var write = 0
    private var count = 0
    private var hopTime: Float = 0
    private var sinceEstimate: Float = 0
    private var scratch: [Float]
    private var scores: [Float]

    /// The detected tempo (already folded), 0 until there's one.
    private(set) var detectedBPM: Float = 0
    private(set) var confidence: Float = 0
    /// The last estimate's winner, in standard deviations above the other candidates.
    private(set) var lastPeakiness: Float = 0
    /// Measured on synthetic tracks: real beats stand out by 3.7–6.3 standard deviations,
    /// noise by ~2.6. Below 3 counts as no rhythm; 5.5 and up as fully sure.
    static let peakinessFloor: Float = 3
    static let peakinessSpan: Float = 2.5
    private var candidate: Float = 0
    private var candidateVotes = 0
    /// Where the last estimate put the beat grid, as a beat fraction at `gridTime`.
    private var pendingPhaseError: Double?
    private(set) var state = TempoState()

    init(capacity: Int = 1024) {
        onsets = [Float](repeating: 0, count: capacity)
        scratch = [Float](repeating: 0, count: capacity)
        scores = [Float](repeating: 0, count: capacity)
    }

    /// One onset value per analysis hop. A new hop length (sample rate change) starts over.
    func addOnset(_ value: Float, hopTime: Float, settings: TempoSettings) {
        if abs(hopTime - self.hopTime) > 1e-6 {
            self.hopTime = hopTime
            count = 0
            write = 0
            detectedBPM = 0
            confidence = 0
        }
        onsets[write] = value.isFinite ? max(value, 0) : 0
        write = (write + 1) % onsets.count
        count = min(count + 1, onsets.count)
        sinceEstimate += hopTime
        if sinceEstimate >= Self.estimateEvery {
            sinceEstimate = 0
            estimate(settings: settings)
        }
    }

    /// Advances the beat clock by `dt` (every rendered frame).
    func advance(dt: Float, settings: TempoSettings) {
        if settings.midiClock {
            followClock(dt: dt, settings: settings)
            return
        }
        state.clock = .off
        let bpm = settings.manual ? settings.manualBPM : detectedBPM * settings.multiplier
        state.bpm = bpm
        state.confidence = settings.manual ? 1 : confidence
        guard bpm > 0 else {
            state.beatPulse *= exp(-dt / Self.pulseDecay)
            return
        }
        let before = state.beatPosition
        state.beatPosition += Double(dt * bpm / 60)
        // Ease toward the detected grid (auto mode): a quarter of the error per estimate.
        if !settings.manual, let error = pendingPhaseError {
            pendingPhaseError = nil
            state.beatPosition += error * (abs(error) > 0.25 && confidence > 0.3 ? 0.6 : 0.25)
        }
        if floor(state.beatPosition) > floor(before) {
            state.beatPulse = 1
        } else {
            state.beatPulse *= exp(-dt / Self.pulseDecay)
        }
    }

    /// MIDI clock: the tempo is the clock's, and the beat is placed between ticks from the time
    /// since the last one (at most one tick ahead, so a late tick never makes it jump back).
    /// Start lands the next tick on a beat. With the clock stopped or gone, the beat carries on
    /// at the last tempo so synced motion doesn't freeze mid-set.
    private func followClock(dt: Float, settings: TempoSettings) {
        let r = settings.clock
        let before = state.beatPosition
        let sinceTick = r.lastTick == 0 ? .infinity : FrameClock.seconds(ticks: settings.now &- min(r.lastTick, settings.now))
        state.confidence = 1
        if r.bpm <= 0 {
            state.clock = .waiting
            state.bpm = 0
            state.beatPulse *= exp(-dt / Self.pulseDecay)
            return
        }
        state.bpm = Float(r.bpm)
        if r.running, sinceTick < MIDIClock.gapSeconds {
            state.clock = .receiving
            let target = r.beats + min(sinceTick * r.bpm / 60, 1 / Double(MIDIClock.ticksPerBeat))
            // Ahead of a late tick: hold. Far behind (Start, or a jump): follow at once.
            state.beatPosition = target < before && before - target < 0.5 ? before : target
        } else {
            state.clock = r.running ? .lost : .stopped
            state.beatPosition += Double(dt) * r.bpm / 60
        }
        if floor(state.beatPosition) > floor(before) || state.beatPosition < before - 0.5 {
            state.beatPulse = 1
        } else {
            state.beatPulse *= exp(-dt / Self.pulseDecay)
        }
    }

    /// Tap tempo: a beat happened `secondsAgo`. Moves the grid so it lands there.
    func alignBeat(secondsAgo: Float) {
        guard state.bpm > 0 else { return }
        let fractionNow = Double(secondsAgo * state.bpm / 60)
        let current = state.beatPosition - floor(state.beatPosition)
        var error = (fractionNow - floor(fractionNow)) - current
        error -= (error).rounded()
        state.beatPosition += error
    }

    // MARK: Estimation

    private func estimate(settings: TempoSettings) {
        guard hopTime > 0 else { return }
        let n = min(count, Int(Self.historySeconds / hopTime))
        guard Float(n) * hopTime >= Self.minimumSeconds else { return }

        // Oldest → newest, mean removed.
        var mean: Float = 0
        for i in 0..<n {
            let v = onsets[(write - n + i + onsets.count) % onsets.count]
            scratch[i] = v
            mean += v
        }
        mean /= Float(n)
        var energy: Float = 0
        for i in 0..<n {
            scratch[i] -= mean
            energy += scratch[i] * scratch[i]
        }
        guard energy > 1e-6 else { return }

        let lagMin = max(2, Int((60 / (Self.searchBPM.upperBound * hopTime)).rounded(.down)))
        let lagMax = min(n / 2, Int((60 / (Self.searchBPM.lowerBound * hopTime)).rounded(.up)))
        guard lagMax > lagMin + 2 else { return }

        func autocorrelation(_ lag: Int) -> Float {
            guard lag < n else { return 0 }
            var sum: Float = 0
            for i in lag..<n { sum += scratch[i] * scratch[i - lag] }
            return sum / Float(n - lag) / (energy / Float(n))
        }

        var best = lagMin
        var bestScore = -Float.infinity
        for lag in lagMin...lagMax {
            let bpm = 60 / (Float(lag) * hopTime)
            // Prefer tempos near 120 (one octave either side), and periods whose double repeats too.
            let octaves = log2(bpm / 120)
            let prior = exp(-0.5 * (octaves / 0.9) * (octaves / 0.9))
            let score = (autocorrelation(lag) + 0.5 * autocorrelation(lag * 2)) * prior
            scores[lag] = score
            if score > bestScore {
                bestScore = score
                best = lag
            }
        }
        // Sub-hop precision: fit a parabola through the peak.
        var lag = Float(best)
        if best > lagMin, best < lagMax {
            let a = scores[best - 1], b = scores[best], c = scores[best + 1]
            let denom = a - 2 * b + c
            if abs(denom) > 1e-9 { lag += 0.5 * (a - c) / denom }
        }
        // How far the winner stands out from all the candidates (in standard deviations): a
        // real beat towers over the rest; noise always has *some* best lag, but not by much.
        var sum: Float = 0
        var sumSq: Float = 0
        for l in lagMin...lagMax {
            sum += scores[l]
            sumSq += scores[l] * scores[l]
        }
        let candidates = Float(lagMax - lagMin + 1)
        let scoreMean = sum / candidates
        let spread = max((sumSq / candidates - scoreMean * scoreMean).squareRoot(), 1e-6)
        lastPeakiness = (bestScore - scoreMean) / spread
        let periodicity = max(0, min(1, (lastPeakiness - Self.peakinessFloor) / Self.peakinessSpan))
        var bpm = 60 / (lag * hopTime)
        while bpm < settings.minBPM { bpm *= 2 }
        while bpm >= settings.minBPM * 2 { bpm /= 2 }

        confidence += (periodicity - confidence) * 0.5
        guard periodicity > 0 else { return }   // nothing rhythmic: keep what we had

        if detectedBPM == 0 {
            detectedBPM = bpm
        } else if abs(bpm - detectedBPM) / detectedBPM < 0.03 {
            detectedBPM += (bpm - detectedBPM) * 0.3   // same tempo: refine
            candidateVotes = 0
        } else if candidateVotes > 0, abs(bpm - candidate) / candidate < 0.03 {
            candidateVotes += 1
            if candidateVotes >= 3 {   // a new tempo, seen three times in a row
                detectedBPM = bpm
                candidateVotes = 0
            }
        } else {
            candidate = bpm
            candidateVotes = 1
        }
        findPhase(samples: n, bpm: detectedBPM * settings.multiplier)
    }

    /// Where the beats fall: the offset (in hops before now) whose comb of beat times collects
    /// the most onset energy. Stores the beat clock's error for `advance` to ease out.
    private func findPhase(samples n: Int, bpm: Float) {
        guard bpm > 0 else { return }
        let period = 60 / (bpm * hopTime)   // hops per beat
        let steps = max(1, Int(period.rounded()))
        var bestOffset = 0
        var bestSum = -Float.infinity
        for offset in 0..<steps {
            var sum: Float = 0
            var t = Float(offset)
            while Int(t) < n {
                // scratch is oldest → newest; offset counts back from the newest sample.
                sum += max(scratch[n - 1 - Int(t)], 0)
                t += period
            }
            if sum > bestSum {
                bestSum = sum
                bestOffset = offset
            }
        }
        // A beat was `bestOffset` hops ago, so we're that far into the current beat.
        let fraction = Double(Float(bestOffset) / period)
        let current = state.beatPosition - floor(state.beatPosition)
        var error = fraction - current
        error -= error.rounded()
        pendingPhaseError = error
    }
}
