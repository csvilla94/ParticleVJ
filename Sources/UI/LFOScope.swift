import SwiftUI

/// One LFO as a scope draws it. `flipped` when it reaches its target through a negative depth,
/// so the wave shows the way it actually moves that parameter.
struct LFOTrace {
    let shape: LFOShape
    /// 0…1 through the current cycle.
    let position: Float
    /// The LFO's output now, −1…1.
    let value: Float
    let color: Color
    var flipped = false
    var enabled = true
}

/// LFO motion: each trace's waveform over one cycle (drawn from its shape; no history kept)
/// with a dot where it is now. Wander isn't periodic, so it shows just the dot drifting up and
/// down. A single small Canvas: redrawing it with the live stats costs next to nothing, and
/// only these views follow the stats, not the panels around them.
struct LFOScope: View {
    let traces: [LFOTrace]

    init(traces: [LFOTrace]) { self.traces = traces }

    init(shape: LFOShape, position: Float, value: Float, color: Color) {
        traces = [LFOTrace(shape: shape, position: position, value: value, color: color)]
    }

    var body: some View {
        Canvas { context, size in
            let mid = size.height / 2
            let amp = size.height / 2 - 4
            var axis = Path()
            axis.move(to: CGPoint(x: 0, y: mid))
            axis.addLine(to: CGPoint(x: size.width, y: mid))
            context.stroke(axis, with: .color(.secondary.opacity(0.35)), lineWidth: 1)

            for trace in traces {
                let sign: CGFloat = trace.flipped ? -1 : 1
                let alpha = trace.enabled ? 1.0 : 0.35
                let x: CGFloat
                if trace.shape == .wander {
                    x = size.width / 2
                } else {
                    var wave = Path()
                    let steps = 64
                    for k in 0...steps {
                        let t = Double(k) / Double(steps)
                        let y = mid - sign * CGFloat(CameraLFO.wave(trace.shape, t)) * amp
                        let p = CGPoint(x: CGFloat(t) * size.width, y: y)
                        if k == 0 { wave.move(to: p) } else { wave.addLine(to: p) }
                    }
                    context.stroke(wave, with: .color(trace.color.opacity(0.5 * alpha)), lineWidth: 1.5)
                    x = CGFloat(trace.position) * size.width
                }
                let v = sign * CGFloat(min(max(trace.value, -1), 1))
                let dot = CGRect(x: x - 4, y: mid - v * amp - 4, width: 8, height: 8)
                context.fill(Path(ellipseIn: dot), with: .color(trace.color.opacity(alpha)))
            }
        }
        .accessibilityHidden(true)
    }
}
