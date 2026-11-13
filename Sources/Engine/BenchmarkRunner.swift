import Foundation
import Metal

/// Headless benchmark sweep (`--benchmark out.csv`): particle count × output size × sprite
/// size, writing one CSV row per configuration.
///
/// Each configuration renders uncapped (as fast as the GPU accepts, three frames in flight)
/// instead of paced at the target rate. A saturated GPU runs at full clock, so throughput
/// and per-pass times measure capacity; paced runs let macOS lower the GPU clock and
/// stretch every pass, which made M1.3–M1.5 readings vary ~3× for the same scene.
/// Source is the animated test signal (no video decode), Syphon isn't involved, and the
/// preview isn't drawn: the numbers are the particle pipeline alone.
final class BenchmarkRunner {
    struct Config {
        let count: Int
        let width: Int
        let height: Int
        let size: Float
    }

    static let counts = [100_000, 250_000, 500_000, 1_000_000, 1_500_000, 2_000_000]
    static let sizes: [(Int, Int)] = [(1920, 1080), (2560, 1440), (3840, 2160)]
    static let spriteSizes: [Float] = [1, 3, 8]

    /// `--benchmark-quick`: 4K only, 3 px sprites (for comparing a feature on / off).
    static var allConfigs: [Config] {
        if CommandLine.arguments.contains("--benchmark-quick") {
            return counts.map { Config(count: $0, width: 3840, height: 2160, size: 3) }
        }
        return sizes.flatMap { size in
            spriteSizes.flatMap { sprite in
                counts.map { Config(count: $0, width: size.0, height: size.1, size: sprite) }
            }
        }
    }

    private let gpu: GPUContext
    private let output: URL
    private let warmup: Double
    private let measure: Double
    private let progress: @Sendable (String) -> Void

    init(gpu: GPUContext, output: URL, warmup: Double = 1.0, measure: Double = 2.0,
         progress: @escaping @Sendable (String) -> Void) {
        self.gpu = gpu
        self.output = output
        self.warmup = warmup
        self.measure = measure
        self.progress = progress
    }

    /// Runs on its own thread; calls `completion` there when done.
    func start(completion: @escaping @Sendable (Result<URL, Error>) -> Void) {
        let thread = Thread { [self] in
            do {
                try run()
                completion(.success(output))
            } catch {
                completion(.failure(error))
            }
        }
        thread.name = "ParticleVJ.benchmark"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    private func run() throws {
        let configs = Self.allConfigs
        let renderer = try Renderer(gpu: gpu, outputWidth: 3840, outputHeight: 2160,
                                    framesInFlight: RenderLoop.framesInFlight)
        let perf = PerfMonitor(device: gpu.device, framesInFlight: RenderLoop.framesInFlight)
        let inFlight = DispatchSemaphore(value: RenderLoop.framesInFlight)
        let clockStart = FrameClock.now()

        let overrides = CommandLine.arguments.enumerated()
            .filter { $0.element == "--set" && $0.offset + 1 < CommandLine.arguments.count }
            .map { CommandLine.arguments[$0.offset + 1] }.joined(separator: " ")
        var csv = "# ParticleVJ benchmark, \(Date()), uncapped GPU-bound, test signal source, no Syphon client, no preview"
            + (overrides.isEmpty ? "" : ", set: \(overrides)") + "\n"
        csv += "particles,width,height,sprite_px,fps,frame_ms,work_ms,work_max_ms,source_ms,mips_ms,sim_ms,draw_ms,tonemap_ms,depth_ms,person_ms,post_ms,bloom_ms,trails_ms,edge_trails_ms,within_12ms\n"

        var slot = 0
        var frameIndex: UInt32 = 0
        for (n, config) in configs.enumerated() {
            progress("Benchmark \(n + 1)/\(configs.count): \(config.count.formatted()) particles, "
                     + "\(config.width)×\(config.height), \(Int(config.size)) px")
            try renderer.resize(width: config.width, height: config.height)
            // `--set id=value` launch arguments apply too (e.g. cloud.enabled=1).
            let snapshot = ParamSnapshot.defaults(overriding: AppState.launchOverrides().merging([
                .particleCount: Float(config.count), .particleSize: config.size,
            ]) { _, sweep in sweep })
            let settings = ParticleSettings(snapshot)

            /// Encodes frames back to back until `seconds` pass; returns frames and particles.
            func render(for seconds: Double) -> (frames: Int, particles: Int) {
                let end = FrameClock.now() + FrameClock.ticks(seconds: seconds)
                var frames = 0
                var particles = 0
                while FrameClock.now() < end {
                    autoreleasepool {
                        inFlight.wait()
                        guard let cmd = gpu.queue.makeCommandBuffer() else { inFlight.signal(); return }
                        var u = FrameUniforms()
                        u.outputSize = SIMD2(UInt32(config.width), UInt32(config.height))
                        u.time = Float(FrameClock.seconds(ticks: FrameClock.now() - clockStart))
                        u.hueSpeed = snapshot[.testHueSpeed]
                        u.brightness = snapshot[.testBrightness]
                        u.frameIndex = frameIndex
                        let result = renderer.encodeFrame(into: cmd, slot: slot, uniforms: u, video: nil,
                                                          mode: .particles, particleSettings: settings,
                                                          dt: 1.0 / 60.0, perf: perf)
                        particles = result.particleCount
                        let completedSlot = slot
                        cmd.addCompletedHandler { buffer in
                            perf.frameCompleted(buffer, slot: completedSlot, encoded: result.passes)
                            inFlight.signal()
                        }
                        cmd.commit()
                        frames += 1
                        frameIndex &+= 1
                        slot = (slot + 1) % RenderLoop.framesInFlight
                    }
                }
                return (frames, particles)
            }

            /// Waits for every frame in flight, so timing ends when the GPU is done.
            func drain() {
                for _ in 0..<RenderLoop.framesInFlight { inFlight.wait() }
                for _ in 0..<RenderLoop.framesInFlight { inFlight.signal() }
            }

            _ = render(for: warmup)   // re-seed, clocks up
            drain()
            perf.recalibrate()
            while perf.takeWindow() == nil {}

            let start = FrameClock.now()
            let (frames, particles) = render(for: measure)
            drain()
            let elapsed = FrameClock.seconds(ticks: FrameClock.now() - start)
            var window: GPUWindow?
            while window == nil { window = perf.takeWindow() }
            let t = window!.timing

            let fps = Double(frames) / elapsed
            let frameMs = 1000 / fps
            func ms(_ pass: GPUPass) -> String { String(format: "%.3f", t.passMs[pass.rawValue]) }
            csv += "\(particles),\(config.width),\(config.height),\(Int(config.size)),"
                + String(format: "%.1f,%.3f,%.3f,%.3f,", fps, frameMs, t.workMs, t.workMaxMs)
                + "\(ms(.source)),\(ms(.mips)),\(ms(.simulate)),\(ms(.particles)),\(ms(.tonemap)),"
                + "\(ms(.depth)),\(ms(.person)),\(ms(.post)),\(ms(.bloom)),\(ms(.trails)),\(ms(.edgeTrails)),"
                + (frameMs <= 12 ? "yes" : "no") + "\n"
        }

        try csv.write(to: output, atomically: true, encoding: .utf8)
    }
}
