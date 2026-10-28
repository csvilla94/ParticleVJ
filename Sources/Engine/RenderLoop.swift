import Foundation
import Metal
import QuartzCore

/// What the UI shows in the status bar. Produced by the render thread ~30×/s.
struct FrameStats: Sendable {
    var fps: Double = 0
    var targetFPS: Double = 60
    var cpuMs: Double = 0
    var gpu = GPUFrameTiming()
    var passTimingAvailable = false
    var particleCount = 0
    var outputWidth = 0
    var outputHeight = 0
    var syphonName = ""
    var syphonHasClients = false
    var previewVisible = false
    var droppedFrames = 0
}

/// Where the preview should be presented. Set by the main thread; the render
/// thread reads it without blocking.
struct PreviewTarget: @unchecked Sendable {
    var layer: CAMetalLayer?
    var visible = false
}

/// Dedicated high-priority render thread with its own frame clock. It keeps
/// rendering and publishing to Syphon when the window is hidden or minimized,
/// and never waits on the main thread, audio, or file I/O.
final class RenderLoop {
    static let framesInFlight = 3

    let renderer: Renderer
    let syphon: SyphonOutput
    let perf: PerfMonitor
    let stats = TryLockBox(FrameStats())
    let preview = TryLockBox(PreviewTarget())

    private let params: TryLockBox<ParamSnapshot>
    private let running = TryLockBox(false)
    private let inFlight = DispatchSemaphore(value: RenderLoop.framesInFlight)
    private var thread: Thread?

    init(renderer: Renderer, syphon: SyphonOutput, params: TryLockBox<ParamSnapshot>) {
        self.renderer = renderer
        self.syphon = syphon
        self.params = params
        perf = PerfMonitor(device: renderer.gpu.device, framesInFlight: Self.framesInFlight)
    }

    func start() {
        guard thread == nil else { return }
        running.set(true)
        let t = Thread { [weak self] in self?.run() }
        t.name = "ParticleVJ.render"
        t.qualityOfService = .userInteractive
        t.stackSize = 1 << 20
        thread = t
        t.start()
    }

    func stop() {
        running.set(false)
        thread = nil
    }

    private func run() {
        var clock = FrameClock()
        var snapshot = params.get()
        var preview = PreviewTarget()
        var frameIndex: UInt32 = 0
        var slot = 0
        var dropped = 0

        var fpsEMA = 0.0
        var cpuEMA = 0.0
        var lastFrameTime = FrameClock.now()
        var lastStatsTime = lastFrameTime
        var lastCalibration = lastFrameTime
        let statsInterval = FrameClock.ticks(seconds: 1.0 / 30.0)
        let calibrationInterval = FrameClock.ticks(seconds: 1.0)

        while running.tryGet() ?? true {
            autoreleasepool {
                if let s = params.tryGet() { snapshot = s }
                if let p = self.preview.tryGet() { preview = p }
                let targetFPS = Double(snapshot[.outputTargetFPS])

                clock.waitForNextFrame(fps: targetFPS)

                // Waits on the GPU only (never on another thread's lock). A short
                // timeout keeps the loop alive if the GPU stalls; that frame is dropped.
                guard inFlight.wait(timeout: .now() + .milliseconds(100)) == .success else {
                    dropped += 1
                    return
                }

                let cpuStart = FrameClock.now()
                guard let cmd = renderer.gpu.queue.makeCommandBuffer() else {
                    inFlight.signal()
                    dropped += 1
                    return
                }
                cmd.label = "Frame \(frameIndex)"

                var u = FrameUniforms()
                u.outputSize = SIMD2<UInt32>(UInt32(renderer.outputTexture.width), UInt32(renderer.outputTexture.height))
                u.time = Float(clock.elapsed)
                u.hueSpeed = snapshot[.testHueSpeed]
                u.brightness = snapshot[.testBrightness]
                u.testPattern = snapshot.bool(.testPattern) ? 1 : 0
                u.frameIndex = frameIndex

                renderer.encodeOutput(into: cmd, slot: slot, uniforms: u, perf: perf)
                syphon.publish(renderer.outputTexture, on: cmd)

                var previewEncoded = false
                if preview.visible, let layer = preview.layer, let drawable = layer.nextDrawable() {
                    renderer.encodePreview(into: cmd, drawable: drawable, slot: slot, perf: perf)
                    cmd.present(drawable)
                    previewEncoded = true
                }

                let completedSlot = slot
                let perf = self.perf
                let semaphore = inFlight
                cmd.addCompletedHandler { buffer in
                    perf.frameCompleted(buffer, slot: completedSlot, previewEncoded: previewEncoded)
                    semaphore.signal()
                }
                cmd.commit()

                let now = FrameClock.now()
                let cpuMs = FrameClock.seconds(ticks: now - cpuStart) * 1000
                let dt = FrameClock.seconds(ticks: now - lastFrameTime)
                lastFrameTime = now
                if dt > 0 {
                    fpsEMA = fpsEMA == 0 ? 1 / dt : fpsEMA * 0.95 + (1 / dt) * 0.05
                }
                cpuEMA = cpuEMA == 0 ? cpuMs : cpuEMA * 0.95 + cpuMs * 0.05

                if now - lastCalibration > calibrationInterval {
                    perf.recalibrate()
                    lastCalibration = now
                }
                if now - lastStatsTime > statsInterval {
                    lastStatsTime = now
                    var s = FrameStats()
                    s.fps = fpsEMA
                    s.targetFPS = targetFPS
                    s.cpuMs = cpuEMA
                    s.gpu = perf.latestGPU.tryGet() ?? GPUFrameTiming()
                    s.passTimingAvailable = perf.supportsPassTiming
                    s.particleCount = 0
                    s.outputWidth = renderer.outputTexture.width
                    s.outputHeight = renderer.outputTexture.height
                    s.syphonName = syphon.name
                    s.syphonHasClients = syphon.hasClients
                    s.previewVisible = previewEncoded
                    s.droppedFrames = dropped
                    stats.trySet(s)
                }

                frameIndex &+= 1
                slot = (slot + 1) % Self.framesInFlight
            }
        }

        // Drain in-flight frames before the thread exits.
        for _ in 0..<Self.framesInFlight { _ = inFlight.wait(timeout: .now() + .milliseconds(500)) }
        for _ in 0..<Self.framesInFlight { inFlight.signal() }
    }
}
