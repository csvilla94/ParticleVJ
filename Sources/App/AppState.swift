import AppKit
import Combine
import Foundation
import Metal
import SwiftUI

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
    let audio: AudioCapture
    let modMatrix: ModMatrix
    let presets: PresetStore
    let randomizer: LookRandomizer
    let midi: MIDIController
    let clips = ClipLibrary()
    let windowCapture = WindowCapture()
    /// The finished output fullscreen on a chosen screen (owner request, 2026-11-19).
    let fullscreen = FullscreenOutput()
    /// The YouTube window's page and video tracking, made the first time it's opened (so
    /// YouTube isn't loaded in the background unless it's used).
    private var youtubeController: YouTubeController?
    var youtube: YouTubeController {
        if let youtubeController { return youtubeController }
        let made = YouTubeController(capture: windowCapture, player: videoPlayer)
        youtubeController = made
        return made
    }
    /// The render loop's stats, refreshed ~30× a second. Its own object, so only the views
    /// that show live values re-render that often (the whole window did, making sliders lag).
    let live = LiveStats()
    @Published private(set) var startupError: String?
    /// The name Resolume lists under Sources → Syphon. Text, so it's an output setting
    /// rather than a registry parameter.
    /// `--syphon-name "Name"` sets it at launch (scripted tests next to a running copy).
    @Published private(set) var syphonName: String = {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--syphon-name"), i + 1 < args.count { return args[i + 1] }
        return AppState.defaultSyphonName
    }()

    private(set) var renderLoop: RenderLoop?
    private var benchmark: BenchmarkRunner?
    private var device: MTLDevice?
    private var activity: NSObjectProtocol?
    private var statsTimer: Timer?
    private var terminateObserver: NSObjectProtocol?

    init() {
        let registry = ParameterRegistry()
        self.registry = registry
        videoPlayer = VideoPlayer(registry: registry)
        audio = AudioCapture()
        modMatrix = ModMatrix()
        presets = PresetStore(registry: registry, modMatrix: modMatrix)
        presets.tempoBPM = { [live] in Double(live.stats.tempo.bpm) }
        randomizer = LookRandomizer(registry: registry)
        midi = MIDIController(registry: registry, presets: presets, randomizer: randomizer)
        videoPlayer.onLeaveLive = { [weak self, windowCapture] in
            self?.youtubeController?.sourceLeft()
            Task { await windowCapture.stop() }
        }
        Self.applyLaunchSettings(to: registry)
        do {
            let gpu = try GPUContext()
            let renderer = try Renderer(gpu: gpu, outputWidth: Self.outputWidth, outputHeight: Self.outputHeight,
                                        framesInFlight: RenderLoop.framesInFlight)
            device = gpu.device
            // `--benchmark out.csv`: run the headless sweep instead of the live engine, then quit.
            if let i = CommandLine.arguments.firstIndex(of: "--benchmark") {
                let path = i + 1 < CommandLine.arguments.count ? CommandLine.arguments[i + 1] : "benchmark.csv"
                startBenchmark(gpu: gpu, output: URL(fileURLWithPath: path))
                return
            }
            let syphon = SyphonOutput(name: syphonName, device: gpu.device)
            let loop = RenderLoop(renderer: renderer, syphon: syphon, params: registry.snapshotBox,
                                  video: videoPlayer.sourceBox, audioRing: audio.ring,
                                  routes: modMatrix.box, midiClock: midi.clock)
            renderLoop = loop
            fullscreen.attach(loop.screenOutput)

            // Stops App Nap and timer throttling while we're live.
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .latencyCritical, .idleSystemSleepDisabled],
                reason: "Rendering and publishing live visuals over Syphon")
            loop.start()
            midi.start()
            startLaunchWindowCapture()
            startLaunchYouTube()
            // `--fullscreen "text"` (scripted tests): the output on the first screen whose name contains it.
            if let i = CommandLine.arguments.firstIndex(of: "--fullscreen"), i + 1 < CommandLine.arguments.count {
                let needle = CommandLine.arguments[i + 1].lowercased()
                if let screen = fullscreen.screens.first(where: { $0.name.lowercased().contains(needle) }) {
                    fullscreen.show(on: screen)
                    FileHandle.standardError.write(Data("--fullscreen: on \(screen.label), screen held: \(fullscreen.isScreenCaptured)\n".utf8))
                } else {
                    FileHandle.standardError.write(Data("--fullscreen: no screen matching “\(needle)” among \(fullscreen.screens.map(\.label))\n".utf8))
                }
            }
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

    /// `--set depth.source=1 --set camera.yaw=0 …`: start with these parameter values
    /// (for scripted tests). They go through the registry like any control.
    private static func applyLaunchSettings(to registry: ParameterRegistry) {
        for (id, value) in launchOverrides() { registry.set(id, value) }
    }

    /// The `--set id=value` launch arguments (also used by the benchmark).
    nonisolated static func launchOverrides() -> [ParamID: Float] {
        let args = CommandLine.arguments
        var overrides: [ParamID: Float] = [:]
        for (i, arg) in args.enumerated() where arg == "--set" && i + 1 < args.count {
            let parts = args[i + 1].split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2, let id = ParamID(rawValue: parts[0]), let value = Float(parts[1]) else {
                FileHandle.standardError.write(Data("Ignoring --set \(args[i + 1])\n".utf8))
                continue
            }
            overrides[id] = value
        }
        return overrides
    }

    /// `--youtube <link>` (scripted tests): the YouTube window on that page, as the source.
    private var launchYouTubeWindow: NSWindow?
    private func startLaunchYouTube() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--youtube"), i + 1 < args.count, let url = URL(string: args[i + 1]) else { return }
        let youtube = self.youtube
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 1280, height: 800),
                              styleMask: [.titled, .resizable, .closable], backing: .buffered, defer: false)
        window.title = "YouTube"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: YouTubeView().environmentObject(youtube))
        window.orderFront(nil)
        launchYouTubeWindow = window
        youtube.webView.load(URLRequest(url: url))
        youtube.useAsSource()
    }

    /// `--capture-window "text"` (scripted tests): capture the first window whose app name or
    /// title contains the text, as if picked from the Window menu.
    private func startLaunchWindowCapture() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--capture-window"), i + 1 < args.count else { return }
        let needle = args[i + 1].lowercased()
        let capture = windowCapture, player = videoPlayer
        Task { @MainActor in
            await capture.refresh()
            guard let window = capture.windows.first(where: { $0.label.lowercased().contains(needle) }) else {
                FileHandle.standardError.write(Data("--capture-window: no window matching “\(needle)” among \(capture.windows.map(\.label)) \(capture.error ?? "")\n".utf8))
                return
            }
            guard let source = await capture.start(window) else {
                FileHandle.standardError.write(Data("--capture-window: \(capture.error ?? "failed")\n".utf8))
                return
            }
            player.showLive(source, name: window.label, width: Int(window.size.width), height: Int(window.size.height))
        }
    }

    private func startBenchmark(gpu: GPUContext, output: URL) {
        startupError = "Benchmark starting…"
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .latencyCritical, .idleSystemSleepDisabled], reason: "Benchmark")
        let runner = BenchmarkRunner(gpu: gpu, output: output) { [weak self] message in
            Task { @MainActor in self?.startupError = message }
        }
        benchmark = runner
        runner.start { result in
            Task { @MainActor in
                switch result {
                case .success(let url): print("Benchmark written to \(url.path)")
                case .failure(let error): FileHandle.standardError.write(Data("Benchmark failed: \(error)\n".utf8))
                }
                NSApplication.shared.terminate(nil)
            }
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
        live.stats = loop.stats.get()
    }

    private func shutdown() {
        statsTimer?.invalidate()
        // The render thread stops the Syphon server as it exits.
        renderLoop?.stop()
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }
}

/// Live render stats for the UI. Observe this (not AppState) to follow meters and modulation.
@MainActor
final class LiveStats: ObservableObject {
    @Published var stats = FrameStats()
}
