import Metal

/// GPU passes that get their own timestamp pair. Syphon's internal blit is not
/// instrumentable; it shows up as the difference between total and the passes.
enum GPUPass: Int, CaseIterable, Sendable {
    case source
    case mips
    case depth
    case person
    case simulate
    case particles
    case post
    case bloom
    case trails
    case edgeTrails
    case tonemap
    case preview

    var label: String {
        switch self {
        case .source: return "Source"
        case .mips: return "Mips"
        case .depth: return "Depth"
        case .person: return "Person"
        case .simulate: return "Sim"
        case .particles: return "Draw"
        case .post: return "Post"
        case .bloom: return "Bloom"
        case .trails: return "Trails"
        case .edgeTrails: return "Edge trails"
        case .tonemap: return "Tonemap"
        case .preview: return "Preview"
        }
    }

    /// Passes encoded in the output frame's command buffer (the preview has its own).
    static let framePasses: [GPUPass] = allCases.filter { $0 != .preview }
}

/// GPU timings over one stats window (about a second), in milliseconds.
///
/// "Work" is the sum of our timed passes: what this app costs the GPU. "Span" is the output
/// command buffer's start-to-end time, which also counts time spent waiting on other GPU
/// work (other frames in flight, the preview, Resolume, video decode); in M1.5 it read
/// ~12 ms while the passes summed to ~2.4 ms, so it's shown for reference only.
struct GPUFrameTiming: Sendable {
    /// Average and worst per-frame sum of timed passes (output frame + preview).
    var workMs: Double = 0
    var workMaxMs: Double = 0
    /// Average and worst output-frame command buffer span (includes Syphon's copy).
    var frameMs: Double = 0
    var frameMaxMs: Double = 0
    /// Average preview command buffer time (0 when the preview isn't shown).
    var previewMs: Double = 0
    /// Average per pass, over the frames that ran it.
    var passMs: [Double] = Array(repeating: 0, count: GPUPass.allCases.count)

    var spanMs: Double { frameMs + previewMs }
}

/// Raw sums for one stats window, filled from Metal's completion handlers.
struct GPUWindow: Sendable {
    var frames = 0
    var frameMsSum = 0.0
    var frameMsMax = 0.0
    var previews = 0
    var previewMsSum = 0.0
    var passMsSum: [Double] = Array(repeating: 0, count: GPUPass.allCases.count)
    var passCount: [Int] = Array(repeating: 0, count: GPUPass.allCases.count)
    /// Worst single output frame's pass sum.
    var framePassMax = 0.0

    var timing: GPUFrameTiming {
        var t = GPUFrameTiming()
        if frames > 0 {
            t.frameMs = frameMsSum / Double(frames)
            t.frameMaxMs = frameMsMax
        }
        if previews > 0 { t.previewMs = previewMsSum / Double(previews) }
        for i in passMsSum.indices where passCount[i] > 0 {
            t.passMs[i] = passMsSum[i] / Double(passCount[i])
        }
        let previewPass = t.passMs[GPUPass.preview.rawValue]
        // Work per output frame: passes that don't run every frame (source and mips when the
        // picture is unchanged, AI depth captures) count by how often they ran, not in full.
        let perFrame = frames > 0
            ? passMsSum.indices.filter { $0 != GPUPass.preview.rawValue }.reduce(0) { $0 + passMsSum[$1] } / Double(frames)
            : 0
        t.workMs = perFrame + previewPass
        t.workMaxMs = framePassMax + previewPass
        return t
    }
}

/// Per-pass GPU timing via stage-boundary timestamp counters, with a fallback to
/// whole-command-buffer time when the device doesn't support counter sampling.
final class PerfMonitor {
    private let device: MTLDevice
    private let sampleBuffer: MTLCounterSampleBuffer?
    private let samplesPerFrame = GPUPass.allCases.count * 2

    /// Filled by Metal's completion threads; the render thread swaps it out once per
    /// stats window without blocking (`takeWindow`).
    private let window = TryLockBox(GPUWindow())

    /// Returns the window collected so far and starts a new one, or nil if a completion
    /// handler holds the lock right now (try again next frame).
    func takeWindow() -> GPUWindow? { window.tryExchange(GPUWindow()) }

    // GPU-tick → nanosecond calibration, measured against mach_absolute_time.
    private let calibration = TryLockBox(Calibration())
    private struct Calibration {
        var anchorCPU: UInt64 = 0
        var anchorGPU: MTLTimestamp = 0
        var nsPerTick: Double = 1
    }

    var supportsPassTiming: Bool { sampleBuffer != nil }

    init(device: MTLDevice, framesInFlight: Int) {
        self.device = device
        var buffer: MTLCounterSampleBuffer?
        if device.supportsCounterSampling(.atStageBoundary),
           let set = device.counterSets?.first(where: { $0.name == MTLCommonCounterSet.timestamp.rawValue }) {
            let desc = MTLCounterSampleBufferDescriptor()
            desc.counterSet = set
            desc.storageMode = .shared
            desc.sampleCount = framesInFlight * GPUPass.allCases.count * 2
            desc.label = "PerfMonitor.timestamps"
            buffer = try? device.makeCounterSampleBuffer(descriptor: desc)
        }
        sampleBuffer = buffer

        let (_, gpu) = device.sampleTimestamps()
        calibration.set(Calibration(anchorCPU: FrameClock.now(), anchorGPU: gpu, nsPerTick: 1))
    }

    /// Attaches start/end timestamps for `pass` in frame slot `slot` to a render pass.
    /// Samples the fragment stage only: a pass's vertex stage can start early and wait on
    /// the previous pass's output, which would double-count that pass's time. The particle
    /// draw is vertex-heavy, so it's sampled from vertex start instead.
    func attach(_ pass: GPUPass, slot: Int, to descriptor: MTLRenderPassDescriptor) {
        guard let sampleBuffer else { return }
        let base = sampleIndex(pass, slot: slot)
        let attachment = descriptor.sampleBufferAttachments[0]!
        attachment.sampleBuffer = sampleBuffer
        let fromVertex = pass == .particles
        attachment.startOfVertexSampleIndex = fromVertex ? base : MTLCounterDontSample
        attachment.endOfVertexSampleIndex = MTLCounterDontSample
        attachment.startOfFragmentSampleIndex = fromVertex ? MTLCounterDontSample : base
        attachment.endOfFragmentSampleIndex = base + 1
    }

    func attach(_ pass: GPUPass, slot: Int, to descriptor: MTLComputePassDescriptor) {
        guard let sampleBuffer else { return }
        let base = sampleIndex(pass, slot: slot)
        let attachment = descriptor.sampleBufferAttachments[0]!
        attachment.sampleBuffer = sampleBuffer
        attachment.startOfEncoderSampleIndex = base
        attachment.endOfEncoderSampleIndex = base + 1
    }

    func attach(_ pass: GPUPass, slot: Int, to descriptor: MTLBlitPassDescriptor) {
        guard let sampleBuffer else { return }
        let base = sampleIndex(pass, slot: slot)
        let attachment = descriptor.sampleBufferAttachments[0]!
        attachment.sampleBuffer = sampleBuffer
        attachment.startOfEncoderSampleIndex = base
        attachment.endOfEncoderSampleIndex = base + 1
    }

    private func sampleIndex(_ pass: GPUPass, slot: Int) -> Int {
        slot * samplesPerFrame + pass.rawValue * 2
    }

    /// Re-measures the GPU tick rate. Call from the render thread about once a second.
    func recalibrate() {
        guard let cal = calibration.tryGet() else { return }
        let (_, gpu) = device.sampleTimestamps()
        let now = FrameClock.now()
        let wallNs = FrameClock.seconds(ticks: now - cal.anchorCPU) * 1e9
        guard gpu > cal.anchorGPU, wallNs > 1e8 else { return }
        let nsPerTick = wallNs / Double(gpu - cal.anchorGPU)
        calibration.trySet(Calibration(anchorCPU: now, anchorGPU: gpu, nsPerTick: nsPerTick))
    }

    /// Call from the output frame's completion handler with the passes it encoded.
    /// Only those passes are averaged, so a mode switch doesn't leave stale numbers.
    func frameCompleted(_ commandBuffer: MTLCommandBuffer, slot: Int, encoded: Set<GPUPass>) {
        let frameMs = max(0, commandBuffer.gpuEndTime - commandBuffer.gpuStartTime) * 1000
        let times: [(GPUPass, Double)] = GPUPass.framePasses.compactMap { pass in
            guard encoded.contains(pass), let ms = passTime(pass, slot: slot) else { return nil }
            return (pass, ms)
        }
        let passSum = times.reduce(0) { $0 + $1.1 }
        window.mutate { w in
            w.frames += 1
            w.frameMsSum += frameMs
            w.frameMsMax = max(w.frameMsMax, frameMs)
            w.framePassMax = max(w.framePassMax, passSum)
            for (pass, ms) in times {
                w.passMsSum[pass.rawValue] += ms
                w.passCount[pass.rawValue] += 1
            }
        }
    }

    /// Call from the preview command buffer's completion handler.
    func previewCompleted(_ commandBuffer: MTLCommandBuffer, slot: Int) {
        let previewMs = max(0, commandBuffer.gpuEndTime - commandBuffer.gpuStartTime) * 1000
        let passMs = passTime(.preview, slot: slot)
        window.mutate { w in
            w.previews += 1
            w.previewMsSum += previewMs
            if let passMs {
                w.passMsSum[GPUPass.preview.rawValue] += passMs
                w.passCount[GPUPass.preview.rawValue] += 1
            }
        }
    }

    private func passTime(_ pass: GPUPass, slot: Int) -> Double? {
        guard let sampleBuffer, let nsPerTick = calibration.tryGet()?.nsPerTick else { return nil }
        let base = sampleIndex(pass, slot: slot)
        guard let data = try? sampleBuffer.resolveCounterRange(base ..< base + 2) else { return nil }
        return data.withUnsafeBytes { raw -> Double? in
            let stamps = raw.bindMemory(to: MTLCounterResultTimestamp.self)
            guard stamps.count == 2 else { return nil }
            let start = stamps[0].timestamp
            let end = stamps[1].timestamp
            guard start != MTLCounterErrorValue, end != MTLCounterErrorValue, end > start else { return nil }
            return Double(end - start) * nsPerTick / 1e6
        }
    }
}
