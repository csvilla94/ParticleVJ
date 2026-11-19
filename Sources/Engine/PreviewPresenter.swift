import Foundation
import Metal
import QuartzCore

/// Presents the output texture into the preview layer on its own thread.
///
/// `CAMetalLayer.nextDrawable()` blocks until the window server frees a drawable,
/// and the window server throttles windows that aren't frontmost (to ~30 Hz). If the
/// render thread waited on it, Syphon output would drop with the preview. Instead the
/// render thread only signals "new frame" here, and this thread does the waiting.
/// The preview is still a consumer of the single output texture: nothing is re-rendered.
final class PreviewPresenter {
    let target = TryLockBox(PreviewTarget())

    private let renderer: Renderer
    /// Nil for the fullscreen output (its draw isn't counted as the preview's).
    private let perf: PerfMonitor?
    private let name: String
    private let frameReady = DispatchSemaphore(value: 0)
    private let inFlight = DispatchSemaphore(value: RenderLoop.framesInFlight)
    private let running = TryLockBox(false)
    private let lastPresented = TryLockBox(UInt64(0))
    /// The most recently committed output texture (it changes when the resolution does).
    private let latestFrame = TryLockBox<MTLTexture?>(nil)
    private var thread: Thread?

    /// `perf` nil and another `name` make the fullscreen output presenter (owner request,
    /// 2026-11-19): the same output texture on a second screen, still never re-rendered.
    init(renderer: Renderer, perf: PerfMonitor?, name: String = "preview") {
        self.renderer = renderer
        self.perf = perf
        self.name = name
    }

    func start() {
        guard thread == nil else { return }
        running.set(true)
        let t = Thread { [weak self] in self?.run() }
        t.name = "ParticleVJ.\(name)"
        t.qualityOfService = .userInitiated
        thread = t
        t.start()
    }

    func stop() {
        running.set(false)
        frameReady.signal()
        thread = nil
    }

    /// Called by the render thread after committing a frame. Never blocks: if the preview
    /// thread holds the lock, it keeps showing the previous texture this once.
    func notifyFrameCommitted(_ output: MTLTexture) {
        latestFrame.trySet(output)
        frameReady.signal()
    }

    /// True if a preview frame was presented in the last quarter second. Non-blocking.
    /// The preview thread can stamp `lastPresented` after the caller read `now`, so a
    /// stamp later than `now` counts as presenting (and must not underflow).
    func isPresenting(now: UInt64) -> Bool {
        guard let last = lastPresented.tryGet(), last > 0 else { return false }
        return last >= now || now - last < FrameClock.ticks(seconds: 0.25)
    }

    private func run() {
        var slot = 0
        while running.get() {
            frameReady.wait()
            // Coalesce: if several frames landed while we were blocked, show only the latest.
            while frameReady.wait(timeout: .now()) == .success {}
            guard running.get() else { break }

            autoreleasepool {
                let target = self.target.get()
                guard target.visible, let layer = target.layer, let source = latestFrame.get() else { return }
                guard inFlight.wait(timeout: .now() + .milliseconds(100)) == .success else { return }
                guard let drawable = layer.nextDrawable(),
                      let cmd = renderer.gpu.queue.makeCommandBuffer() else {
                    inFlight.signal()
                    return
                }
                cmd.label = name
                // Same queue as the render thread, so this reads the most recently
                // committed output frame; Metal orders it against the next frame's writes.
                renderer.encodePreview(into: cmd, drawable: drawable, source: source, slot: slot, perf: perf)
                cmd.present(drawable)
                let completedSlot = slot
                let perf = self.perf
                let semaphore = inFlight
                cmd.addCompletedHandler { buffer in
                    perf?.previewCompleted(buffer, slot: completedSlot)
                    semaphore.signal()
                }
                cmd.commit()
                lastPresented.set(FrameClock.now())
                slot = (slot + 1) % RenderLoop.framesInFlight
            }
        }
    }
}
