import Foundation
import Metal
import QuartzCore

/// What the UI shows in the status bar. Timing figures cover the last stats window
/// (about one second), so they read steadily and still show spikes as maxima.
struct FrameStats: Sendable {
    var fps: Double = 0
    var targetFPS: Double = 60
    /// Longest gap between two frames in the window (spikes show up here).
    var frameMaxMs: Double = 0
    var cpuMs: Double = 0
    var cpuMaxMs: Double = 0
    var gpu = GPUFrameTiming()
    var passTimingAvailable = false
    var particleCount = 0
    var outputWidth = 0
    var outputHeight = 0
    var alphaOutput = false
    var syphonName = ""
    var syphonHasClients = false
    var previewVisible = false
    /// The fullscreen output presented a frame in the last quarter second.
    var screenOutputPresenting = false
    var droppedFrames = 0
    var resizeError: String?
    var hasVideo = false
    var videoWidth = 0
    var videoHeight = 0
    /// Distinct decoded video frames shown per second (should match the clip's frame rate).
    var videoFPS: Double = 0
    /// AI depth (nil when Depth source isn't AI): model state, results per second, average
    /// model time, and whether the particles are using a result yet.
    var depthState: DepthModelState?
    var depthMapsPerSecond: Double = 0
    var depthLatencyMs: Double = 0
    var depthInUse = false
    /// Person cut-out (nil when off): Vision's state, masks per second, average time per mask.
    var personState: DepthModelState?
    var personMapsPerSecond: Double = 0
    var personLatencyMs: Double = 0
    /// Audio input level after Input gain (linear), from the render thread's meter.
    var audio = AudioLevels()
    /// Band levels and transients (the M2.3 modulation sources), and hits per second per band.
    var bands = AudioBands()
    /// This frame's modulation offset per parameter index, in its units (empty: no routes).
    var modulation: [Float] = []
    var bandHitsPerSecond = SIMD3<Float>(repeating: 0)
    /// LFO 1…4 outputs (−1…1).
    var lfos = SIMD4<Float>(repeating: 0)
    var lfoCyclePositions = SIMD4<Float>(repeating: 0)
    /// Detected or tapped tempo and the beat clock.
    var tempo = TempoState()
    /// Auto quality (M4.4): the current step (0 = full) and recent changes.
    var qualityLevel = 0
    var qualityEvents: [QualityEvent] = []
    /// Palette cycle: what's showing, what's next, and when.
    var paletteCycle = PaletteCycle()
}

/// What the AI depth map was computed from. When it changes, results for the old source
/// are no longer used and the smoothed map jumps to the first new one.
private struct DepthSourceKey: Equatable {
    var video: ObjectIdentifier?
    var videoSize: SIMD2<UInt32>
    var outputSize: SIMD2<UInt32>
    var fillMode: UInt32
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
    let perf: PerfMonitor
    let preview: PreviewPresenter
    /// The fullscreen output on a second screen (idle until its window is open).
    let screenOutput: PreviewPresenter
    let stats = TryLockBox(FrameStats())
    /// Nil if its buffers couldn't be created; AI depth then reports as failed.
    let depthEstimator: DepthEstimator?
    /// Nil if its buffers couldn't be created; the cut-out then reports as failed.
    let personSegmenter: PersonSegmenter?

    private let params: TryLockBox<ParamSnapshot>
    private let video: TryLockBox<(any VideoSource)?>
    /// A replacement Syphon server (e.g. after a rename), handed over by the main thread.
    private let pendingSyphon = TryLockBox<SyphonOutput?>(nil)
    private var syphon: SyphonOutput   // render thread only after start()
    private let running = TryLockBox(false)
    private let inFlight = DispatchSemaphore(value: RenderLoop.framesInFlight)
    private var thread: Thread?
    private let audioMeter: AudioMeter   // render thread only after start()
    private let modulator = Modulator()  // render thread only after start()
    private let routes: TryLockBox<(version: Int, routes: [ModRoute])>
    /// Tap tempo: the FrameClock time of the latest tap, handed over by the main thread.
    private let pendingTap = TryLockBox<UInt64?>(nil)
    /// Beat clock from MIDI, for Tempo → Mode → MIDI clock.
    private let midiClock: MIDIClock?

    init(renderer: Renderer, syphon: SyphonOutput, params: TryLockBox<ParamSnapshot>,
         video: TryLockBox<(any VideoSource)?>, audioRing: OpaquePointer,
         routes: TryLockBox<(version: Int, routes: [ModRoute])>, midiClock: MIDIClock? = nil) {
        self.midiClock = midiClock
        self.renderer = renderer
        self.routes = routes
        audioMeter = AudioMeter(ring: audioRing)
        self.syphon = syphon
        self.params = params
        self.video = video
        perf = PerfMonitor(device: renderer.gpu.device, framesInFlight: Self.framesInFlight)
        preview = PreviewPresenter(renderer: renderer, perf: perf)
        screenOutput = PreviewPresenter(renderer: renderer, perf: nil, name: "screenOutput")
        depthEstimator = try? DepthEstimator(device: renderer.gpu.device)
        personSegmenter = try? PersonSegmenter(device: renderer.gpu.device)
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
        screenOutput.start()
    }

    func stop() {
        running.set(false)
        preview.stop()
        screenOutput.stop()
        thread = nil
    }

    /// Main thread: publish under a new Syphon server. The render thread switches to it at
    /// the next frame; the old server is stopped on the main thread afterwards.
    /// Main thread: a tap-tempo tap just happened (lines the beat grid up with it).
    func tapBeat() {
        pendingTap.set(FrameClock.now())
    }

    func replaceSyphon(with server: SyphonOutput) {
        pendingSyphon.set(server)
    }

    private func run() {
        var clock = FrameClock()
        // `base` is what the controls say; `snapshot` is base + this frame's audio modulation.
        var base = params.get()
        var snapshot = base
        // Preset morph (M4.1): `target` is what the controls say; `base` glides toward it.
        var target = base
        var morph: (from: ParamSnapshot, elapsed: Double, duration: Double)?
        var lastMorphID = base.morph?.id ?? 0
        var videoSource: (any VideoSource)?
        var videoFrame: VideoFrame?
        let videoDiag = VideoFrameDiagnostics.enabled ? VideoFrameDiagnostics() : nil
        let statsLog = StatsLog.fromEnvironment()
        var frameIndex: UInt32 = 0
        var slot = 0
        var dropped = 0
        var particleCount = 0
        var resizeError: String?

        // AI depth, render thread side. A "generation" counts changes to what the model
        // should see (a new video frame, a new source); a new input is captured whenever the
        // model is idle and the generation has moved on since the last capture.
        var depthKey: DepthSourceKey?
        var depthSourceID = 0
        var depthGeneration = 0
        var depthCapturedGeneration = -1
        var depthMap: DepthMap?
        var depthSmoothedSourceID = -1
        var depthCounts = (maps: 0, latencyMs: 0.0)
        var depthInUse = false
        var depthWanted = false
        // Person cut-out: the same bookkeeping as AI depth, for Vision's masks.
        var personKey: DepthSourceKey?
        var personSourceID = 0
        var personGeneration = 0
        var personCapturedGeneration = -1
        var personMap: DepthMap?
        var personSmoothedSourceID = -1
        var personCounts = (maps: 0, latencyMs: 0.0)
        var personWanted = false
        var cameraLFO = CameraLFO()
        var turntableDegrees: Double = 0
        var governor = QualityGovernor()
        var lfoBank = LFOBank()
        var flicker = FlickerGenerator()
        var paletteCycle = PaletteCycle()
        var lastClockReading = MIDIClock.Reading()
        /// The output texture that holds a drawn frame (Freeze only holds a real frame, never a
        /// fresh texture after a resize).
        var drawnOutput: ObjectIdentifier?

        // One-second stats window, measured on this thread.
        var windowStart = FrameClock.now()
        var windowFrames = 0
        var windowVideoFrames = 0
        var windowCPUSum = 0.0
        var windowCPUMax = 0.0
        var windowIntervalMax = 0.0
        var lastFrameTime = windowStart
        var lastStatsTime = windowStart
        var shown = FrameStats()   // last completed window, republished at ~30 Hz
        let statsInterval = FrameClock.ticks(seconds: 1.0 / 30.0)
        let windowLength = FrameClock.ticks(seconds: 1.0)

        while running.tryGet() ?? true {
            autoreleasepool {
                if let s = params.tryGet() { target = s }
                if let v = video.tryGet(), v !== videoSource {
                    videoSource = v
                    videoFrame = nil
                    renderer.resetTrails()   // don't smear the old clip into the new one
                }
                if let next = pendingSyphon.tryExchange(nil), let next {
                    let old = syphon
                    syphon = next
                    // Stopping does IPC; keep it off the render thread.
                    DispatchQueue.main.async { old.stop() }
                }
                let targetFPS = Double(snapshot[.outputTargetFPS])

                // Live resolution: reallocate between frames. Frames already on the GPU keep
                // their (old) textures alive, so nothing has to wait.
                let resolution = OutputResolution(rawValue: snapshot[.outputResolution]) ?? .uhd4K
                let size = resolution.size(customWidth: snapshot[.outputCustomWidth],
                                           customHeight: snapshot[.outputCustomHeight])
                do {
                    try renderer.resize(width: size.width, height: size.height)
                    resizeError = nil
                } catch {
                    resizeError = "Couldn't allocate \(size.width)×\(size.height): \(error)"
                }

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

                // Simulation step: time since the previous frame, capped so a stall can't explode springs.
                let simDt = Float(min(FrameClock.seconds(ticks: cpuStart - lastFrameTime), 1.0 / 20.0))
                // Audio: drain what arrived since the last frame (lock-free), then modulation.
                if let m = target.morph, m.id != lastMorphID {
                    lastMorphID = m.id
                    let duration = m.duration(bpm: Double(audioMeter.tempoState.bpm))
                    // From wherever the look is now, even partway through another morph.
                    morph = duration > 0.01 ? (base, 0, duration) : nil
                }
                if let m = morph {
                    let elapsed = m.elapsed + Double(simDt)
                    if elapsed >= m.duration {
                        morph = nil
                        base = target
                    } else {
                        morph = (m.from, elapsed, m.duration)
                        base = Morph.blend(from: m.from, to: target, t: Morph.ease(elapsed / m.duration))
                    }
                } else {
                    base = target
                }
                var tempoSettings = TempoSettings(base)
                if tempoSettings.midiClock {
                    // Keep the last reading if the MIDI thread holds the lock this instant.
                    if let reading = midiClock?.reading() { lastClockReading = reading }
                    tempoSettings.clock = lastClockReading
                    tempoSettings.now = cpuStart
                }
                audioMeter.update(dt: simDt, settings: BandSettings(base), tempo: tempoSettings)
                if let tap = pendingTap.tryExchange(nil), let tap {
                    audioMeter.alignBeat(secondsAgo: Float(FrameClock.seconds(ticks: cpuStart &- min(tap, cpuStart))))
                }
                let tempo = audioMeter.tempoState
                let beatClock = tempo.bpm > 0 ? tempo.beatPosition : nil
                lfoBank.advance(dt: simDt, snapshot: base, beatPosition: beatClock)
                modulator.refresh(from: routes)
                snapshot = modulator.apply(to: base, inputs: ModInputs(bands: audioMeter.bands, lfos: lfoBank.values,
                                                                       beat: tempo.beatPulse),
                                           dt: simDt)

                var isNewVideoFrame = false
                // Pull the frame due when this output frame reaches the screen (about one
                // frame from now). No new frame means we keep showing the last one.
                if let videoSource {
                    // Use the frame's scheduled time, not "now": the render thread wakes a few
                    // ms late by varying amounts, and when output and video frame boundaries
                    // line up that jitter flipped between neighbouring video frames about once
                    // a second (1,505 skips + 1,632 repeats in 24.6 min of the M1.6 soak).
                    let displayTime = clock.scheduledFrameTime + 1.0 / targetFPS
                    isNewVideoFrame = false
                    if let buffer = videoSource.newFrame(forHostTime: displayTime),
                       let frame = renderer.makeVideoFrame(buffer) {
                        videoFrame = frame
                        windowVideoFrames += 1
                        isNewVideoFrame = true
                    }
                    if let videoDiag, let videoFrame { videoDiag.record(videoFrame.pixelBuffer, isNew: isNewVideoFrame) }
                }

                let output = renderer.outputTexture
                var u = FrameUniforms()
                u.outputSize = SIMD2<UInt32>(UInt32(output.width), UInt32(output.height))
                u.time = Float(clock.elapsed)
                u.hueSpeed = snapshot[.testHueSpeed]
                u.brightness = snapshot[.testBrightness]
                u.testPattern = snapshot.bool(.testPattern) ? 1 : 0
                u.frameIndex = frameIndex
                u.alphaOutput = snapshot.bool(.outputAlpha) ? 1 : 0
                u.fillMode = snapshot[.outputFit] == OutputFit.fill.rawValue ? 1 : 0
                if let videoFrame {
                    u.hasVideo = 1
                    u.videoSize = SIMD2<UInt32>(UInt32(videoFrame.texture.width), UInt32(videoFrame.texture.height))
                }

                let mode = OutputMode(rawValue: snapshot[.outputMode]) ?? .particles

                var depthRequest: DepthFrameRequest?
                var depthCapture: (estimator: DepthEstimator, sourceID: Int)?
                // Depth layers use the AI map too, even when Z comes from brightness.
                depthWanted = mode == .particles
                    && (snapshot[.depthSource] == Float(DepthSourceAI.rawValue) || snapshot.bool(.layersEnabled))
                if depthWanted, let estimator = depthEstimator {
                    estimator.activate()
                    let key = DepthSourceKey(video: videoSource.map { ObjectIdentifier($0) },
                                             videoSize: u.videoSize, outputSize: u.outputSize, fillMode: u.fillMode)
                    if key != depthKey {
                        depthKey = key
                        depthSourceID += 1
                        depthGeneration += 1
                    }
                    // The test signal changes every frame; a video only on a new frame.
                    if videoFrame == nil || isNewVideoFrame { depthGeneration += 1 }
                    // Only results for the current source; until one arrives, keep the last.
                    if let latest = estimator.latest.tryGet(), let latest, latest.sourceID == depthSourceID {
                        depthMap = latest
                    }
                    var capture: MTLTexture?
                    if depthGeneration != depthCapturedGeneration, estimator.tryClaimInput() {
                        capture = estimator.inputTexture
                        depthCapturedGeneration = depthGeneration
                        depthCapture = (estimator, depthSourceID)
                    }
                    var blend: Float = 1
                    if let depthMap, depthMap.sourceID == depthSmoothedSourceID {
                        let tau = snapshot[.depthSmoothing]
                        blend = tau > 0.001 ? 1 - exp(-simDt / tau) : 1
                    }
                    depthSmoothedSourceID = depthMap?.sourceID ?? -1
                    depthRequest = DepthFrameRequest(map: depthMap, capture: capture, blend: blend)
                } else {
                    // Off: forget the source so turning AI back on starts from a fresh result.
                    depthKey = nil
                    depthMap = nil
                    depthSmoothedSourceID = -1
                }

                var personRequest: DepthFrameRequest?
                var personCapture: (segmenter: PersonSegmenter, sourceID: Int)?
                personWanted = mode == .particles && snapshot[.personMode] != Float(PersonModeOff.rawValue)
                if personWanted, let segmenter = personSegmenter {
                    segmenter.activate()
                    _ = segmenter.quality.trySet(Int(snapshot[.personQuality].rounded()))
                    let key = DepthSourceKey(video: videoSource.map { ObjectIdentifier($0) },
                                             videoSize: u.videoSize, outputSize: u.outputSize, fillMode: u.fillMode)
                    if key != personKey {
                        personKey = key
                        personSourceID += 1
                        personGeneration += 1
                    }
                    if videoFrame == nil || isNewVideoFrame { personGeneration += 1 }
                    if let latest = segmenter.latest.tryGet(), let latest, latest.sourceID == personSourceID {
                        personMap = latest
                    }
                    var capture: MTLTexture?
                    if personGeneration != personCapturedGeneration, segmenter.tryClaimInput() {
                        capture = segmenter.inputTexture
                        personCapturedGeneration = personGeneration
                        personCapture = (segmenter, personSourceID)
                    }
                    var blend: Float = 1
                    if let personMap, personMap.sourceID == personSmoothedSourceID {
                        let tau = snapshot[.personSmoothing]
                        blend = tau > 0.001 ? 1 - exp(-simDt / tau) : 1
                    }
                    personSmoothedSourceID = personMap?.sourceID ?? -1
                    personRequest = DepthFrameRequest(map: personMap, capture: capture, blend: blend)
                } else {
                    personKey = nil
                    personMap = nil
                    personSmoothedSourceID = -1
                }

                // Camera orbit LFO, around wherever Angle and Tilt are set.
                var particleSettings = ParticleSettings(snapshot)
                let orbit = cameraLFO.advance(dt: simDt, rate: snapshot[.cameraLFORate],
                                              depth: snapshot[.cameraLFODepth],
                                              shape: LFOShape(rawValue: snapshot[.cameraLFOShape]) ?? .sine,
                                              phaseOffsetDegrees: snapshot[.cameraLFOPhase],
                                              syncedPhase: snapshot.bool(.cameraLFOSync)
                                                  ? beatClock.map { $0 / Double(max(snapshot[.cameraLFODivision], 0.25)) }
                                                  : nil)
                if snapshot.bool(.flickerEnabled) {
                    particleSettings.flicker = flicker.advance(
                        dt: simDt, style: FlickerStyle(rawValue: snapshot[.flickerStyle]) ?? .bulb,
                        speed: snapshot[.flickerSpeed], amount: snapshot[.flickerAmount])
                    particleSettings.flickerShadows = snapshot[.flickerShadows]
                    particleSettings.flickerWarmth = snapshot[.flickerWarmth]
                }
                // Turntable: the camera keeps circling at its own speed.
                turntableDegrees = (turntableDegrees + Double(simDt * snapshot[.cameraTurntable])).truncatingRemainder(dividingBy: 360)
                particleSettings.camera.yawDegrees += orbit.x + Float(turntableDegrees)
                particleSettings.camera.pitchDegrees += orbit.y
                paletteCycle.advance(dt: Double(simDt), enabled: snapshot.bool(.colorCycle),
                                     chosen: particleSettings.palette, steps: HalloweenPalettes.all.count + 1,
                                     minutes: snapshot[.colorCycleMinutes], fadeSeconds: snapshot[.colorCycleFade])
                paletteCycle.apply(to: &particleSettings)
                if mode == .particles { governor.current.apply(to: &particleSettings) }

                // Freeze (panic key): nothing is drawn, so the output texture keeps the last frame
                // and goes on being published. Clips keep playing underneath.
                let frozen = snapshot.bool(.showFreeze) && drawnOutput == ObjectIdentifier(output)
                if !frozen { drawnOutput = ObjectIdentifier(output) }
                let result = frozen
                    ? Renderer.FrameResult(passes: [], particleCount: particleCount)
                    : renderer.encodeFrame(into: cmd, slot: slot, uniforms: u, video: videoFrame?.texture,
                                           mode: mode, particleSettings: particleSettings,
                                           dt: simDt, perf: perf, depthRequest: depthRequest,
                                           personRequest: personRequest)
                depthInUse = result.usedAIDepth
                particleCount = result.particleCount
                syphon.publish(output, on: cmd)

                let completedSlot = slot
                let perf = self.perf
                let semaphore = inFlight
                let frameInUse = videoFrame
                let depthInFrame = depthRequest?.map
                let personInFrame = personRequest?.map
                cmd.addCompletedHandler { buffer in
                    // Keep the video texture (and its IOSurface) alive until the GPU is done.
                    withExtendedLifetime(frameInUse) {}
                    withExtendedLifetime(depthInFrame) {}
                    withExtendedLifetime(personInFrame) {}
                    // The model's input is written; hand it over.
                    if let depthCapture { depthCapture.estimator.inputWritten(sourceID: depthCapture.sourceID) }
                    if let personCapture { personCapture.segmenter.inputWritten(sourceID: personCapture.sourceID) }
                    perf.frameCompleted(buffer, slot: completedSlot, encoded: result.passes)
                    semaphore.signal()
                }
                cmd.commit()
                // The preview presents on its own thread; this hand-off never blocks.
                preview.notifyFrameCommitted(output)
                screenOutput.notifyFrameCommitted(output)

                let now = FrameClock.now()
                let cpuMs = FrameClock.seconds(ticks: now - cpuStart) * 1000
                let intervalMs = FrameClock.seconds(ticks: now - lastFrameTime) * 1000
                lastFrameTime = now
                windowFrames += 1
                windowCPUSum += cpuMs
                windowCPUMax = max(windowCPUMax, cpuMs)
                windowIntervalMax = max(windowIntervalMax, intervalMs)

                // Close the window about once a second. If a completion handler holds the GPU
                // window's lock, retry next frame rather than wait.
                let elapsed = now - windowStart
                if elapsed >= windowLength, let gpuWindow = perf.takeWindow() {
                    let seconds = FrameClock.seconds(ticks: elapsed)
                    let previewing = preview.isPresenting(now: now)
                    var s = FrameStats()
                    s.fps = Double(windowFrames) / seconds
                    s.frameMaxMs = windowIntervalMax
                    s.cpuMs = windowCPUSum / Double(max(windowFrames, 1))
                    s.cpuMaxMs = windowCPUMax
                    var gpu = gpuWindow.timing
                    if !previewing {
                        gpu.workMs -= gpu.passMs[GPUPass.preview.rawValue]
                        gpu.workMaxMs -= gpu.passMs[GPUPass.preview.rawValue]
                        gpu.previewMs = 0
                        gpu.passMs[GPUPass.preview.rawValue] = 0
                    }
                    s.gpu = gpu
                    s.videoFPS = videoSource == nil ? 0 : Double(windowVideoFrames) / seconds
                    if let counts = depthEstimator?.takeCounts() { depthCounts = counts }
                    s.depthMapsPerSecond = Double(depthCounts.maps) / seconds
                    s.depthLatencyMs = depthCounts.latencyMs
                    if let counts = personSegmenter?.takeCounts() { personCounts = counts }
                    s.personMapsPerSecond = Double(personCounts.maps) / seconds
                    s.personLatencyMs = personCounts.latencyMs
                    s.depthInUse = depthInUse
                    s.audio = audioMeter.levels
                    s.bands = audioMeter.bands
                    s.bandHitsPerSecond = SIMD3<Float>(audioMeter.takeBandHits()) / Float(seconds)
                    // Auto quality: judge this window (particles mode only).
                    if snapshot.bool(.governorEnabled), mode == .particles {
                        if governor.update(fps: s.fps, targetFPS: targetFPS, frameMaxMs: s.frameMaxMs),
                           let event = governor.events.last {
                            QualityLog.shared.record(event)
                        }
                    } else if governor.level != 0 {
                        governor.reset()
                        if let event = governor.events.last { QualityLog.shared.record(event) }
                    }
                    s.qualityLevel = governor.level
                    s.qualityEvents = governor.events
                    s.paletteCycle = paletteCycle
                    shown = s
                    s.tempo = audioMeter.tempoState
                    s.screenOutputPresenting = screenOutput.isPresenting(now: now)
                    statsLog?.record(s, particles: particleCount, width: output.width, height: output.height,
                                     dropped: dropped)

                    perf.recalibrate()
                    renderer.flushTextureCache()
                    windowStart = now
                    windowFrames = 0
                    windowVideoFrames = 0
                    windowCPUSum = 0
                    windowCPUMax = 0
                    windowIntervalMax = 0
                }

                if now - lastStatsTime > statsInterval {
                    lastStatsTime = now
                    var s = shown
                    s.targetFPS = targetFPS
                    s.passTimingAvailable = perf.supportsPassTiming
                    s.particleCount = particleCount
                    s.outputWidth = output.width
                    s.outputHeight = output.height
                    s.alphaOutput = snapshot.bool(.outputAlpha)
                    s.syphonName = syphon.name
                    s.syphonHasClients = syphon.hasClients
                    s.previewVisible = preview.isPresenting(now: now)
                    s.screenOutputPresenting = screenOutput.isPresenting(now: now)
                    s.droppedFrames = dropped
                    s.resizeError = resizeError
                    s.hasVideo = videoFrame != nil
                    s.videoWidth = videoFrame?.texture.width ?? 0
                    s.videoHeight = videoFrame?.texture.height ?? 0
                    if !depthWanted {
                        s.depthState = nil
                    } else if let estimator = depthEstimator {
                        s.depthState = estimator.state.tryGet() ?? shown.depthState ?? .loading
                    } else {
                        s.depthState = .failed("couldn't create the model's buffers")
                    }
                    s.depthInUse = depthInUse
                    if !personWanted {
                        s.personState = nil
                    } else if let segmenter = personSegmenter {
                        s.personState = segmenter.state.tryGet() ?? shown.personState ?? .loading
                    } else {
                        s.personState = .failed("couldn't create Vision's buffers")
                    }
                    s.audio = audioMeter.levels
                    s.bands = audioMeter.bands
                    s.modulation = modulator.offsets
                    s.lfos = lfoBank.values
                    s.lfoCyclePositions = lfoBank.cyclePositions
                    s.tempo = audioMeter.tempoState
                    stats.trySet(s)
                }

                frameIndex &+= 1
                slot = (slot + 1) % Self.framesInFlight
            }
        }

        // Drain in-flight frames before the thread exits, then retire the server.
        for _ in 0..<Self.framesInFlight { _ = inFlight.wait(timeout: .now() + .milliseconds(500)) }
        for _ in 0..<Self.framesInFlight { inFlight.signal() }
        syphon.stop()
    }
}
