import SwiftUI

struct StatusBar: View {
    let stats: FrameStats

    var body: some View {
        HStack(spacing: 20) {
            item("FPS", String(format: "%.1f / %@", stats.fps, Self.rate(stats.targetFPS)))
            item("GPU", String(format: "%.2f ms", stats.gpu.totalMs), warn: stats.gpu.totalMs > 12)
            if stats.passTimingAvailable {
                // Only passes that ran (Video mode skips the particle passes).
                ForEach(GPUPass.allCases.filter { stats.gpu.passMs[$0.rawValue] > 0 }, id: \.rawValue) { pass in
                    item(pass.label, String(format: "%.2f ms", stats.gpu.passMs[pass.rawValue]))
                }
            }
            item("CPU", String(format: "%.2f ms", stats.cpuMs))
            item("Particles", stats.particleCount.formatted())
            if stats.hasVideo {
                item("Video", String(format: "%d×%d · %.1f fps", stats.videoWidth, stats.videoHeight, stats.videoFPS))
            }
            if stats.droppedFrames > 0 {
                item("Dropped", "\(stats.droppedFrames)", warn: true)
            }
            Spacer()
            Text(syphonStatus)
                .foregroundStyle(stats.syphonHasClients ? .green : .secondary)
        }
        .font(.system(.caption, design: .monospaced))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private var syphonStatus: String {
        let size = "\(stats.outputWidth)×\(stats.outputHeight) @ \(Self.rate(stats.targetFPS))"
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
    }
}
