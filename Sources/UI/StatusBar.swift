import SwiftUI

struct StatusBar: View {
    let stats: FrameStats

    var body: some View {
        // Averages over the last second; "max" is the worst single frame in it.
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 16) {
                item("FPS", String(format: "%.1f / %@", stats.fps, Self.rate(stats.targetFPS)),
                     warn: stats.fps < stats.targetFPS * 0.95)
                item("Frame max", String(format: "%.1f ms", stats.frameMaxMs),
                     warn: stats.frameMaxMs > 1500 / stats.targetFPS)
                // GPU = our timed passes (the cost of this app).
                item("GPU", String(format: "%.2f · max %.2f ms", stats.gpu.workMs, stats.gpu.workMaxMs),
                     warn: stats.gpu.workMs > 12)
                item("CPU", String(format: "%.2f · max %.2f ms", stats.cpuMs, stats.cpuMaxMs))
                item("Particles", stats.particleCount.formatted())
                if stats.hasVideo {
                    item("Video", String(format: "%d×%d · %.1f fps", stats.videoWidth, stats.videoHeight, stats.videoFPS))
                }
                if stats.droppedFrames > 0 {
                    item("Dropped", "\(stats.droppedFrames)", warn: true)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 12) {
                if stats.passTimingAvailable {
                    // Only passes that ran (Video mode skips the particle passes).
                    ForEach(GPUPass.allCases.filter { stats.gpu.passMs[$0.rawValue] > 0 }, id: \.rawValue) { pass in
                        item(pass.label, String(format: "%.2f", stats.gpu.passMs[pass.rawValue]))
                    }
                }
                // Command buffer start→end, including waits on other GPU work: reference only.
                item("span", String(format: "%.1f ms", stats.gpu.spanMs))
                if let error = stats.resizeError {
                    Text(error).foregroundStyle(.orange)
                }
                Spacer(minLength: 12)
                Text(syphonStatus)
                    .foregroundStyle(stats.syphonHasClients ? .green : .secondary)
            }
        }
        .lineLimit(1)
        .font(.system(.caption, design: .monospaced))
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
    }

    private var syphonStatus: String {
        let size = "\(stats.outputWidth)×\(stats.outputHeight) @ \(Self.rate(stats.targetFPS))"
            + (stats.alphaOutput ? " · alpha" : "")
        return stats.syphonHasClients
            ? "Syphon “\(stats.syphonName)”: publishing \(size) · client connected"
            : "Syphon “\(stats.syphonName)”: \(size) · no clients"
    }

    /// "60", "30", "27.5": whole rates without a decimal.
    private static func rate(_ fps: Double) -> String {
        fps.rounded() == fps ? String(Int(fps)) : String(format: "%.1f", fps)
    }

    private func item(_ label: String, _ value: String, warn: Bool = false) -> some View {
        HStack(spacing: 4) {
            Text(label).foregroundStyle(.secondary)
            Text(value).foregroundStyle(warn ? .orange : .primary)
        }
        .fixedSize()
    }
}
