import AppKit
import Combine
import Foundation

/// Owns the engine for the lifetime of the process. Rendering does not depend on
/// any window existing.
@MainActor
final class AppState: ObservableObject {
    static let outputWidth = 3840
    static let outputHeight = 2160
    static let syphonName = "ParticleVJ"

    let registry: ParameterRegistry
    let videoPlayer: VideoPlayer
    @Published private(set) var stats = FrameStats()
    @Published private(set) var startupError: String?

    private(set) var renderLoop: RenderLoop?
    private var activity: NSObjectProtocol?
    private var statsTimer: Timer?
    private var terminateObserver: NSObjectProtocol?

    init() {
        let registry = ParameterRegistry()
        self.registry = registry
        videoPlayer = VideoPlayer(registry: registry)
        do {
            let gpu = try GPUContext()
            let renderer = try Renderer(gpu: gpu, outputWidth: Self.outputWidth, outputHeight: Self.outputHeight,
                                        framesInFlight: RenderLoop.framesInFlight)
            let syphon = SyphonOutput(name: Self.syphonName, device: gpu.device)
            let loop = RenderLoop(renderer: renderer, syphon: syphon, params: registry.snapshotBox,
                                  video: videoPlayer.sourceBox)
            renderLoop = loop

            // Stops App Nap and timer throttling while we're live.
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .latencyCritical, .idleSystemSleepDisabled],
                reason: "Rendering and publishing live visuals over Syphon")
            loop.start()
        } catch {
            startupError = String(describing: error)
        }

        // UI refresh at ~30 Hz so SwiftUI never competes with rendering.
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshStats() }
        }
        RunLoop.main.add(timer, forMode: .common)
        statsTimer = timer

        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.shutdown() }
        }
    }

    private func refreshStats() {
        guard let loop = renderLoop else { return }
        stats = loop.stats.get()
    }

    private func shutdown() {
        statsTimer?.invalidate()
        renderLoop?.stop()
        renderLoop?.syphon.stop()
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }
}
