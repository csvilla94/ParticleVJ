import Metal

/// GPU passes that get their own timestamp pair. Syphon's internal blit is not
/// instrumentable; it shows up as the difference between total and the passes.
enum GPUPass: Int, CaseIterable, Sendable {
    case testSignal
    case preview

    var label: String {
        switch self {
        case .testSignal: return "Signal"
        case .preview: return "Preview"
        }
    }
}

/// GPU timings for one completed frame, in milliseconds.
struct GPUFrameTiming: Sendable {
    var totalMs: Double = 0
    var passMs: [Double] = Array(repeating: 0, count: GPUPass.allCases.count)
}

/// Per-pass GPU timing via stage-boundary timestamp counters, with a fallback to
/// whole-command-buffer time when the device doesn't support counter sampling.
final class PerfMonitor {
    private let device: MTLDevice
    private let sampleBuffer: MTLCounterSampleBuffer?
    private let samplesPerFrame = GPUPass.allCases.count * 2

    /// Written by Metal's completion thread, read (non-blocking) by the render thread.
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
    /// the previous pass's output, which would double-count that pass's time.
    func attach(_ pass: GPUPass, slot: Int, to descriptor: MTLRenderPassDescriptor) {
        guard let sampleBuffer else { return }
        let base = slot * samplesPerFrame + pass.rawValue * 2
        let attachment = descriptor.sampleBufferAttachments[0]!
        attachment.sampleBuffer = sampleBuffer
        attachment.startOfVertexSampleIndex = MTLCounterDontSample
        attachment.endOfVertexSampleIndex = MTLCounterDontSample
        attachment.startOfFragmentSampleIndex = base
        attachment.endOfFragmentSampleIndex = base + 1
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

    /// Call from the command buffer's completion handler.
    func frameCompleted(_ commandBuffer: MTLCommandBuffer, slot: Int, previewEncoded: Bool) {
        var timing = GPUFrameTiming()
        timing.totalMs = max(0, commandBuffer.gpuEndTime - commandBuffer.gpuStartTime) * 1000

        if let sampleBuffer,
           let nsPerTick = calibration.tryGet()?.nsPerTick,
           let data = try? sampleBuffer.resolveCounterRange(slot * samplesPerFrame ..< (slot + 1) * samplesPerFrame) {
            data.withUnsafeBytes { raw in
                let stamps = raw.bindMemory(to: MTLCounterResultTimestamp.self)
                for pass in GPUPass.allCases {
                    if pass == .preview && !previewEncoded { continue }
                    let i = pass.rawValue * 2
                    guard i + 1 < stamps.count else { continue }
                    let start = stamps[i].timestamp
                    let end = stamps[i + 1].timestamp
                    guard start != MTLCounterErrorValue, end != MTLCounterErrorValue, end > start else { continue }
                    timing.passMs[pass.rawValue] = Double(end - start) * nsPerTick / 1e6
                }
            }
        }
        latestGPU.set(timing)
    }
}
