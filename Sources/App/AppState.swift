import AppKit
import Combine
import Foundation
import Metal

/// Owns the engine for the lifetime of the process. Rendering does not depend on
/// any window existing.
@MainActor
final class AppState: ObservableObject {
    /// Startup size; `output.resolution` takes over from the first frame.
    static let outputWidth = 3840
    static let outputHeight = 2160
    static let defaultSyphonName = "ParticleVJ"

    let registry: ParameterRegistry
    let videoPlayer: VideoPlayer
    @Published private(set) var stats = FrameStats()
    @Published private(set) var startupError: String?
    /// The name Resolume lists under Sources → Syphon. Text, so it's an output setting
    /// rather than a registry parameter.
    @Published private(set) var syphonName = AppState.defaultSyphonName

    private(set) var renderLoop: RenderLoop?
    private var device: MTLDevice?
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
            device = gpu.device
            let syphon = SyphonOutput(name: syphonName, device: gpu.device)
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

    /// Publishes under a new Syphon name without stopping rendering. Resolume sees the old
    /// source disappear and the new one appear, so it has to be re-picked there.
    func renameSyphon(to newName: String) {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != syphonName, let device, let loop = renderLoop else { return }
        syphonName = name
        loop.replaceSyphon(with: SyphonOutput(name: name, device: device))
    }

    private func refreshStats() {
        guard let loop = renderLoop else { return }
        stats = loop.stats.get()
    }

    private func shutdown() {
        statsTimer?.invalidate()
        // The render thread stops the Syphon server as it exits.
        renderLoop?.stop()
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }
}
