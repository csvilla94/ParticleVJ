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
    var hasVideo = false
    var videoWidth = 0
    var videoHeight = 0
    /// Distinct decoded video frames shown per second (should match the clip's frame rate).
    var videoFPS: Double = 0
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
    let preview: PreviewPresenter
    let stats = TryLockBox(FrameStats())

    private let params: TryLockBox<ParamSnapshot>
    private let video: TryLockBox<FileVideoSource?>
    private let running = TryLockBox(false)
    private let inFlight = DispatchSemaphore(value: RenderLoop.framesInFlight)
    private var thread: Thread?

    init(renderer: Renderer, syphon: SyphonOutput, params: TryLockBox<ParamSnapshot>,
         video: TryLockBox<FileVideoSource?>) {
        self.renderer = renderer
        self.syphon = syphon
        self.params = params
        self.video = video
        perf = PerfMonitor(device: renderer.gpu.device, framesInFlight: Self.framesInFlight)
        preview = PreviewPresenter(renderer: renderer, perf: perf)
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
        preview.start()
    }

    func stop() {
        running.set(false)
        preview.stop()
        thread = nil
    }

    private func run() {
        var clock = FrameClock()
        var snapshot = params.get()
        var videoSource: FileVideoSource?
        var videoFrame: VideoFrame?
        var videoFramesThisWindow = 0
        var videoFPS = 0.0
        var lastVideoWindow = FrameClock.now()
        let videoDiag = VideoFrameDiagnostics.enabled ? VideoFrameDiagnostics() : nil
        var frameIndex: UInt32 = 0
        var slot = 0
        var dropped = 0
        var particleCount = 0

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
                if let v = video.tryGet(), v !== videoSource {
                    videoSource = v
                    videoFrame = nil
                }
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

                // Pull the frame due when this output frame reaches the screen (about one
                // frame from now). No new frame means we keep showing the last one.
                if let videoSource {
                    let displayTime = CACurrentMediaTime() + 1.0 / targetFPS
                    var isNew = false
                    if let buffer = videoSource.newFrame(forHostTime: displayTime),
                       let frame = renderer.makeVideoFrame(buffer) {
                        videoFrame = frame
                        videoFramesThisWindow += 1
                        isNew = true
                    }
                    if let videoDiag, let videoFrame { videoDiag.record(videoFrame.pixelBuffer, isNew: isNew) }
                }

                var u = FrameUniforms()
                u.outputSize = SIMD2<UInt32>(UInt32(renderer.outputTexture.width), UInt32(renderer.outputTexture.height))
                u.time = Float(clock.elapsed)
                u.hueSpeed = snapshot[.testHueSpeed]
                u.brightness = snapshot[.testBrightness]
                u.testPattern = snapshot.bool(.testPattern) ? 1 : 0
                u.frameIndex = frameIndex
                if let videoFrame {
                    u.hasVideo = 1
                    u.videoSize = SIMD2<UInt32>(UInt32(videoFrame.texture.width), UInt32(videoFrame.texture.height))
                }

                // Simulation step: time since the previous frame, capped so a stall can't explode springs.
                let simDt = Float(min(FrameClock.seconds(ticks: cpuStart - lastFrameTime), 1.0 / 20.0))
                let mode = OutputMode(rawValue: snapshot[.outputMode]) ?? .particles
                let result = renderer.encodeFrame(into: cmd, slot: slot, uniforms: u, video: videoFrame?.texture,
                                                  mode: mode, particleSettings: ParticleSettings(snapshot),
                                                  dt: simDt, perf: perf)
                particleCount = result.particleCount
                syphon.publish(renderer.outputTexture, on: cmd)

                let completedSlot = slot
                let perf = self.perf
                let semaphore = inFlight
                let frameInUse = videoFrame
                cmd.addCompletedHandler { buffer in
                    // Keep the video texture (and its IOSurface) alive until the GPU is done.
                    withExtendedLifetime(frameInUse) {}
                    perf.frameCompleted(buffer, slot: completedSlot, encoded: result.passes)
                    semaphore.signal()
                }
                cmd.commit()
                // The preview presents on its own thread; this signal never blocks.
                preview.notifyFrameCommitted()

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
                    renderer.flushTextureCache()
                    lastCalibration = now
                }
                let videoWindow = now - lastVideoWindow
                if videoWindow >= calibrationInterval {
                    videoFPS = Double(videoFramesThisWindow) / FrameClock.seconds(ticks: videoWindow)
                    videoFramesThisWindow = 0
                    lastVideoWindow = now
                }
                if now - lastStatsTime > statsInterval {
                    lastStatsTime = now
                    var s = FrameStats()
                    s.fps = fpsEMA
                    s.targetFPS = targetFPS
                    s.cpuMs = cpuEMA
                    let previewing = preview.isPresenting(now: now)
                    let gpu = perf.latestGPU.tryGet() ?? GPUFrameTiming()
                    s.gpu = previewing ? gpu : gpu.withoutPreview()
                    s.passTimingAvailable = perf.supportsPassTiming
                    s.particleCount = particleCount
                    s.outputWidth = renderer.outputTexture.width
                    s.outputHeight = renderer.outputTexture.height
                    s.syphonName = syphon.name
                    s.syphonHasClients = syphon.hasClients
                    s.previewVisible = previewing
                    s.droppedFrames = dropped
                    s.hasVideo = videoFrame != nil
                    s.videoWidth = videoFrame?.texture.width ?? 0
                    s.videoHeight = videoFrame?.texture.height ?? 0
                    s.videoFPS = videoSource == nil ? 0 : videoFPS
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
