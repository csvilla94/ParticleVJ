import SwiftUI

/// One LFO's motion: its waveform over one cycle (drawn from the shape, no history kept) with
/// a dot where the LFO is now. Wander isn't periodic, so it shows just the dot drifting up and
/// down. A single small Canvas: redrawing it with the live stats costs next to nothing, and
/// only these views follow the stats, not the panels around them.
struct LFOScope: View {
    let shape: LFOShape
    /// 0…1 through the current cycle.
    let position: Float
    /// The LFO's output now, −1…1.
    let value: Float
    let color: Color

    var body: some View {
        Canvas { context, size in
            let mid = size.height / 2
            let amp = size.height / 2 - 4
            var axis = Path()
            axis.move(to: CGPoint(x: 0, y: mid))
            axis.addLine(to: CGPoint(x: size.width, y: mid))
            context.stroke(axis, with: .color(.secondary.opacity(0.35)), lineWidth: 1)

            let x: CGFloat
            if shape == .wander {
                x = size.width / 2
            } else {
                var wave = Path()
                let steps = 64
                for k in 0...steps {
                    let t = Double(k) / Double(steps)
                    let p = CGPoint(x: CGFloat(t) * size.width, y: mid - CGFloat(CameraLFO.wave(shape, t)) * amp)
                    if k == 0 { wave.move(to: p) } else { wave.addLine(to: p) }
                }
                context.stroke(wave, with: .color(color.opacity(0.5)), lineWidth: 1.5)
                x = CGFloat(position) * size.width
            }
            let dot = CGRect(x: x - 4, y: mid - CGFloat(min(max(value, -1), 1)) * amp - 4, width: 8, height: 8)
            context.fill(Path(ellipseIn: dot), with: .color(color))
        }
        .accessibilityHidden(true)
    }
}
