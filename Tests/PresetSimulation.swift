import XCTest
@testable import ParticleVJ

/// PVJ_SIM_PRESET=<preset.json> PVJ_SIM_OUT=<report.txt>: plays synthesized drum patterns at
/// several tempos through the real BandAnalyzer, Modulator and LFO bank with that preset's
/// values and routes (audio settings as the preset leaves them), and reports what each route
/// does. Offline: no renderer, no screen.
final class PresetSimulation: XCTestCase {
    static let rate: Float = 48_000
    static let fps: Float = 60

    struct Voice { var kick = false, hat = false, stab = false }
    /// 16 steps per bar.
    struct Pattern { let name: String; let steps: [Voice]; let pad: Float }

    static func pattern(_ name: String, kicks: [Int], hats: [Int], stabs: [Int], pad: Float) -> Pattern {
        Pattern(name: name, steps: (0..<16).map { Voice(kick: kicks.contains($0), hat: hats.contains($0), stab: stabs.contains($0)) }, pad: pad)
    }

    static let patterns: [Pattern] = [
        pattern("sparse (kick on 1, pad)", kicks: [0], hats: [], stabs: [], pad: 0.06),
        pattern("four-on-floor", kicks: [0, 4, 8, 12], hats: [2, 6, 10, 14], stabs: [6, 14], pad: 0.04),
        pattern("syncopated", kicks: [0, 3, 6, 10, 11], hats: [0, 2, 4, 6, 8, 10, 12, 14], stabs: [5, 13], pad: 0.04),
        pattern("dense (8th kicks, 16th hats)", kicks: [0, 2, 4, 6, 8, 10, 12, 14], hats: Array(0..<16), stabs: [3, 7, 11, 15], pad: 0.04),
        pattern("quiet passage (pad only)", kicks: [], hats: [], stabs: [], pad: 0.05),
    ]

    /// Renders audio from `start` to `end` seconds, tempo given by `bpm(t)`.
    final class Synth {
        var phase16: Double = 0        // position in 16th steps
        var voices: [(kind: Int, age: Float, phase: Float)] = []
        var noise: UInt32 = 1
        var lastNoise: Float = 0
        var padPhase = SIMD3<Float>(repeating: 0)
        /// Kick body decay (s): 0.07 punchy, longer for boomy kicks.
        var kickDecay: Float = 0.07

        func render(count: Int, bpm: Double, pattern: Pattern, into out: inout [Float]) -> Int {
            var kicks = 0
            let stepPerSample = bpm / 60 * 4 / Double(PresetSimulation.rate)
            for n in 0..<count {
                let before = Int(phase16)
                phase16 += stepPerSample
                if Int(phase16) != before || (n == 0 && phase16 == stepPerSample) {
                    let v = pattern.steps[Int(phase16) % 16]
                    if v.kick { voices.append((0, 0, 0)); kicks += 1 }
                    if v.hat { voices.append((1, 0, 0)) }
                    if v.stab { voices.append((2, 0, 0)) }
                }
                var s: Float = 0
                let dt = 1 / PresetSimulation.rate
                for i in voices.indices {
                    let age = voices[i].age
                    switch voices[i].kind {
                    case 0:
                        let f = 50 + 100 * exp(-age / 0.025)
                        voices[i].phase += 2 * .pi * f * dt
                        // 2 ms fade-in so the start isn't a broadband click.
                        s += 0.8 * sin(voices[i].phase) * exp(-age / kickDecay) * min(age / 0.002, 1)
                    case 1:
                        noise = noise &* 1_664_525 &+ 1_013_904_223
                        let w = Float(noise >> 8) / Float(1 << 24) * 2 - 1
                        s += 0.25 * (w - lastNoise) * exp(-age / 0.02)
                        lastNoise = w
                    default:
                        s += 0.12 * exp(-age / 0.2) * (sin(2 * .pi * 330 * age) + sin(2 * .pi * 440 * age) + sin(2 * .pi * 660 * age))
                    }
                    voices[i].age += dt
                }
                voices.removeAll { $0.age > 0.6 }
                padPhase += SIMD3(220, 277, 330) * (2 * .pi * dt)
                padPhase = padPhase - (padPhase / (2 * .pi)).rounded(.down) * (2 * .pi)
                s += pattern.pad * (sin(padPhase.x) + sin(padPhase.y) + sin(padPhase.z))
                out[n] = s
            }
            return kicks
        }
    }

    struct Trace { var midDB: [Float] = [], low: [Float] = [], mid: [Float] = [], high: [Float] = [], bloom: [Float] = [], depth: [Float] = [], size: [Float] = [], yaw: [Float] = [], kicksAtFrame: [Int] = [], hits = 0 }

    static func run(preset: Preset, pattern: Pattern, seconds: Float, bpm: (Float) -> Double, warmup: Float = 4,
                    kickDecay: Float = 0.07) -> Trace {
        let base = ParamSnapshot.defaults(overriding: preset.resolvedValues)
        let settings = BandSettings(base)
        let analyzer = BandAnalyzer()
        let modulator = Modulator()
        modulator.setRoutes(preset.routes)
        var lfos = LFOBank()
        let synth = Synth()
        synth.kickDecay = kickDecay
        let perFrame = Int(rate / fps)
        var buffer = [Float](repeating: 0, count: perFrame)
        var trace = Trace()
        let frames = Int((seconds + warmup) * fps)
        let dt = 1 / fps
        for f in 0..<frames {
            let t = Float(f) / fps - warmup
            let kicks = synth.render(count: perFrame, bpm: bpm(max(t, 0)), pattern: pattern, into: &buffer)
            buffer.withUnsafeBufferPointer { analyzer.process($0.baseAddress!, count: perFrame, sampleRate: rate, settings: settings) }
            analyzer.advanceFrame(dt: dt, settings: settings, live: true)
            lfos.advance(dt: dt, snapshot: base)
            let out = modulator.apply(to: base, inputs: ModInputs(bands: analyzer.output, lfos: lfos.values), dt: dt)
            let hits = analyzer.takeHits()
            guard t >= 0 else { continue }
            trace.hits += Int(hits.x)
            trace.low.append(analyzer.output.level.x)
            trace.midDB.append(analyzer.output.decibels.y)
            trace.mid.append(analyzer.output.level.y)
            trace.high.append(analyzer.output.level.z)
            trace.bloom.append(out[.bloomAmount])
            trace.depth.append(out[.depthAmount])
            trace.size.append(out[.particleSize])
            trace.yaw.append(out[.cameraYaw])
            trace.kicksAtFrame.append(kicks)
        }
        return trace
    }

    static func pct(_ xs: [Float], _ p: Float) -> Float {
        guard !xs.isEmpty else { return 0 }
        let s = xs.sorted()
        return s[min(s.count - 1, Int(Float(s.count - 1) * p))]
    }

    static func report(_ name: String, _ tr: Trace, preset: Preset, seconds: Float) -> String {
        let base = ParamSnapshot.defaults(overriding: preset.resolvedValues)
        let b0 = base[.bloomAmount]
        let bloomRoute = preset.routes.first { $0.target == .bloomAmount }
        let bTop = bloomRoute.map { $0.toValue(base: b0, param: ParameterRegistry.definition(.bloomAmount)) } ?? b0
        let lift = max(bTop - b0, 1e-6)
        let frac = tr.bloom.map { ($0 - b0) / lift }
        // Per kick: peak in the 150 ms after, floor in the 40 ms before the next.
        var peaks: [Float] = [], floors: [Float] = []
        let kickFrames = tr.kicksAtFrame.indices.filter { tr.kicksAtFrame[$0] > 0 }
        for (k, i) in kickFrames.enumerated() {
            let end = min(i + 9, frac.count)
            peaks.append(frac[i..<end].max() ?? 0)
            if k + 1 < kickFrames.count {
                let j = kickFrames[k + 1]
                floors.append(frac[max(i, j - 3)..<j].min() ?? 0)
            }
        }
        let kickCount = kickFrames.count
        let elevated = Float(frac.filter { $0 > 0.5 }.count) / Float(max(frac.count, 1))
        let d0 = base[.depthAmount], s0 = base[.particleSize]
        let lv = String(format: "  band levels p10/p50/p90: low %.2f/%.2f/%.2f mid %.2f/%.2f/%.2f (mid dBFS p50 %.0f) high %.2f/%.2f/%.2f\n",
                        pct(tr.low, 0.1), pct(tr.low, 0.5), pct(tr.low, 0.9), pct(tr.mid, 0.1), pct(tr.mid, 0.5), pct(tr.mid, 0.9), pct(tr.midDB, 0.5),
                        pct(tr.high, 0.1), pct(tr.high, 0.5), pct(tr.high, 0.9))
        return name + "\n" + lv + String(format: "%@  kicks %d, low hits %d | bloom lift (share of %.3f→%.3f): mean %.2f, p90 %.2f, time >50%% %.0f%%, median peak/hit %.2f, median floor before next kick %.2f\n  depth %.3f: mean %.3f max %.3f | size %.2f: mean %.2f max %.2f\n",
                      "", kickCount, tr.hits, b0, bTop, frac.reduce(0, +) / Float(max(frac.count, 1)), pct(frac, 0.9), elevated * 100,
                      pct(peaks, 0.5), pct(floors, 0.5),
                      d0, tr.depth.reduce(0, +) / Float(max(tr.depth.count, 1)), tr.depth.max() ?? 0,
                      s0, tr.size.reduce(0, +) / Float(max(tr.size.count, 1)), tr.size.max() ?? 0)
    }

    func testSimulate() throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["PVJ_SIM_PRESET"], let out = env["PVJ_SIM_OUT"] else { throw XCTSkip("simulation only") }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let preset = try decoder.decode(Preset.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
        var text = "Preset: \(preset.name)\n"
        let seconds: Float = 16
        for bpm in [124.0, 148, 172] {
            text += "\n== \(Int(bpm)) BPM ==\n"
            for p in Self.patterns {
                text += Self.report(p.name, Self.run(preset: preset, pattern: p, seconds: seconds, bpm: { _ in bpm }), preset: preset, seconds: seconds)
            }
        }
        text += "\n== Boomy kicks (150 ms body), four-on-floor ==\n"
        for bpm in [124.0, 172] {
            text += Self.report("\(Int(bpm)) BPM", Self.run(preset: preset, pattern: Self.patterns[1], seconds: seconds, bpm: { _ in bpm }, kickDecay: 0.15), preset: preset, seconds: seconds)
        }
        text += "\n== Tempo changes (four-on-floor) ==\n"
        let ramp = Self.run(preset: preset, pattern: Self.patterns[1], seconds: 24, bpm: { t in 124 + Double(min(t / 16, 1)) * 48 })
        text += Self.report("ramp 124 → 172 over 16 s", ramp, preset: preset, seconds: 24)
        let jump = Self.run(preset: preset, pattern: Self.patterns[1], seconds: 16, bpm: { t in t < 8 ? 172 : 124 })
        text += Self.report("jump 172 → 124 at 8 s", jump, preset: preset, seconds: 16)

        // Yaw: 60 s of the LFO through its route.
        let yaw = Self.run(preset: preset, pattern: Self.patterns.last!, seconds: 60, bpm: { _ in 124 }).yaw
        var crossings: [Int] = []
        let mid = ((yaw.max() ?? 0) + (yaw.min() ?? 0)) / 2
        for i in 1..<yaw.count where yaw[i - 1] < mid && yaw[i] >= mid { crossings.append(i) }
        let periods = zip(crossings.dropFirst(), crossings).map { Float($0 - $1) / Self.fps }
        var maxStep: Float = 0
        for i in 1..<yaw.count { maxStep = max(maxStep, abs(yaw[i] - yaw[i - 1])) }
        text += String(format: "\n== Yaw ==\n  min %.2f° max %.2f°, period %.2f s (%d cycles), largest per-frame step %.4f°\n",
                       yaw.min() ?? 0, yaw.max() ?? 0, periods.isEmpty ? 0 : periods.reduce(0, +) / Float(periods.count), periods.count, maxStep)
        try text.write(toFile: out, atomically: true, encoding: .utf8)
    }
}
