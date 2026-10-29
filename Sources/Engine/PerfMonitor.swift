import Metal

/// GPU passes that get their own timestamp pair. Syphon's internal blit is not
/// instrumentable; it shows up as the difference between total and the passes.
enum GPUPass: Int, CaseIterable, Sendable {
    case source
    case mips
    case simulate
    case particles
    case tonemap
    case preview

    var label: String {
        switch self {
        case .source: return "Source"
        case .mips: return "Mips"
        case .simulate: return "Sim"
        case .particles: return "Draw"
        case .tonemap: return "Tonemap"
        case .preview: return "Preview"
        }
    }

    /// Passes encoded in the output frame's command buffer (the preview has its own).
    static let framePasses: [GPUPass] = allCases.filter { $0 != .preview }
}

/// Latest GPU timings, in milliseconds. The output frame (including Syphon's blit) and
/// the preview run in separate command buffers; `totalMs` is their sum.
struct GPUFrameTiming: Sendable {
    var frameMs: Double = 0
    var previewMs: Double = 0
    var passMs: [Double] = Array(repeating: 0, count: GPUPass.allCases.count)

    var totalMs: Double { frameMs + previewMs }

    /// Drops preview numbers when the preview isn't being presented, so they don't go stale.
    func withoutPreview() -> GPUFrameTiming {
        var t = self
        t.previewMs = 0
        t.passMs[GPUPass.preview.rawValue] = 0
        return t
    }
}

/// Per-pass GPU timing via stage-boundary timestamp counters, with a fallback to
/// whole-command-buffer time when the device doesn't support counter sampling.
final class PerfMonitor {
    private let device: MTLDevice
    private let sampleBuffer: MTLCounterSampleBuffer?
    private let samplesPerFrame = GPUPass.allCases.count * 2

    /// Written by Metal's completion threads, read (non-blocking) by the render thread.
    let latestGPU = TryLockBox(GPUFrameTiming())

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
    /// Passes it skipped read as zero, so numbers from an earlier mode don't linger.
    func frameCompleted(_ commandBuffer: MTLCommandBuffer, slot: Int, encoded: Set<GPUPass>) {
        let frameMs = max(0, commandBuffer.gpuEndTime - commandBuffer.gpuStartTime) * 1000
        let times: [(GPUPass, Double)] = GPUPass.framePasses.map { pass in
            (pass, encoded.contains(pass) ? (passTime(pass, slot: slot) ?? 0) : 0)
        }
        latestGPU.mutate { t in
            t.frameMs = frameMs
            for (pass, ms) in times { t.passMs[pass.rawValue] = ms }
        }
    }

    /// Call from the preview command buffer's completion handler.
    func previewCompleted(_ commandBuffer: MTLCommandBuffer, slot: Int) {
        let previewMs = max(0, commandBuffer.gpuEndTime - commandBuffer.gpuStartTime) * 1000
        let passMs = passTime(.preview, slot: slot)
        latestGPU.mutate { t in
            t.previewMs = previewMs
            if let passMs { t.passMs[GPUPass.preview.rawValue] = passMs }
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
