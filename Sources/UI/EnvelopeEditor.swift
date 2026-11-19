import SwiftUI

/// A route's ADSR, edited two ways (owner request, 2026-11-19): drag the curve itself (the
/// peak sets Attack, the next point Decay and Sustain, the last Release; the round handle in
/// the middle of each segment bends it), or use the sliders below. Ready-made shapes in a menu.
struct EnvelopeEditor: View {
    let route: ModRoute
    @EnvironmentObject private var modMatrix: ModMatrix

    private var env: ModEnvelope { route.envelope ?? ModEnvelope() }
    private func set(_ change: @escaping (inout ModEnvelope) -> Void) {
        modMatrix.update(route.id) { r in
            var e = r.envelope ?? ModEnvelope()
            change(&e)
            r.envelope = e
        }
    }

    static let shapes: [(name: String, env: ModEnvelope)] = {
        func make(_ a: Float, _ d: Float, _ s: Float, _ r: Float, _ ac: Float = 0, _ dc: Float = 0.5, _ rc: Float = 0.5) -> ModEnvelope {
            var e = ModEnvelope()
            (e.attack, e.decay, e.sustain, e.release) = (a, d, s, r)
            (e.attackCurve, e.decayCurve, e.releaseCurve) = (ac, dc, rc)
            return e
        }
        return [
            ("Pluck: quick hit, gone", make(0.005, 0.18, 0, 0.15)),
            ("Punch: hit, then holds a little", make(0.005, 0.3, 0.35, 0.5)),
            ("Swell: rises slowly, long tail", make(1.2, 0.4, 0.8, 1.8, -0.6, 0.3, 0.3)),
            ("Gate: on while the sound is there", make(0.01, 0, 1, 0.08)),
            ("Bloom: slow rise, slow fall", make(0.6, 0.8, 0.5, 2.5, -0.3, 0.4, -0.3)),
        ]
    }()

    var body: some View {
        let color = ModGraphView.color(route.source)
        VStack(alignment: .leading, spacing: 6) {
            EnvelopeCurve(env: env, color: color) { change in set(change) }
                .frame(height: 96)
            row("Attack", value: env.attack, range: ModEnvelope.attackRange, text: time(env.attack)) { v in set { $0.attack = v } }
            row("Decay", value: env.decay, range: ModEnvelope.decayRange, text: time(env.decay)) { v in set { $0.decay = v } }
            row("Sustain", value: env.sustain, range: 0...1, text: String(format: "%.0f%%", env.sustain * 100)) { v in set { $0.sustain = v } }
            row("Release", value: env.release, range: ModEnvelope.releaseRange, text: time(env.release)) { v in set { $0.release = v } }
            row("Trigger", value: env.threshold, range: 0.01...0.99, text: String(format: "%.0f%%", env.threshold * 100)) { v in set { $0.threshold = v } }
                .help("How loud the source must get to start the envelope. It releases when the source drops back below.")
            HStack {
                Menu("Shapes") {
                    ForEach(Self.shapes, id: \.name) { shape in
                        Button(shape.name) {
                            set { e in
                                let threshold = e.threshold
                                e = shape.env
                                e.threshold = threshold
                            }
                        }
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                Spacer()
                Button("Straighten curves") { set { $0.attackCurve = 0; $0.decayCurve = 0; $0.releaseCurve = 0 } }
                    .buttonStyle(.borderless)
                    .font(.caption)
            }
        }
    }

    private func row(_ label: String, value: Float, range: ClosedRange<Float>, text: String,
                     set: @escaping (Float) -> Void) -> some View {
        HStack(spacing: 6) {
            Text(label).font(.caption).foregroundStyle(.secondary).frame(width: 50, alignment: .leading)
            Slider(value: Binding(get: { Double(value) }, set: { set((Float($0) * 1000).rounded() / 1000) }),
                   in: Double(range.lowerBound)...Double(range.upperBound))
            Text(text).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 52, alignment: .trailing)
        }
    }

    private func time(_ t: Float) -> String { t < 1 ? String(format: "%.0f ms", t * 1000) : String(format: "%.2f s", t) }
}

/// The ADSR drawn and draggable. Attack, Decay and Release each get a quarter of the width
/// (square-root scaled, so short times are easy to set) and Sustain a fixed quarter.
private struct EnvelopeCurve: View {
    let env: ModEnvelope
    let color: Color
    let change: (@escaping (inout ModEnvelope) -> Void) -> Void
    @State private var bendStart: Float?

    private let pad: CGFloat = 8

    var body: some View {
        GeometryReader { geo in
            let g = Geometry(env: env, size: geo.size, pad: pad)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08))
                // Trigger level, faint.
                Canvas { context, size in
                    var grid = Path()
                    grid.move(to: CGPoint(x: g.p3.x, y: pad)); grid.addLine(to: CGPoint(x: g.p3.x, y: size.height - pad))
                    context.stroke(grid, with: .color(.secondary.opacity(0.25)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    let path = g.path()
                    var fill = path
                    fill.addLine(to: CGPoint(x: g.p4.x, y: g.y(0)))
                    fill.addLine(to: CGPoint(x: g.p0.x, y: g.y(0)))
                    fill.closeSubpath()
                    context.fill(fill, with: .color(color.opacity(0.18)))
                    context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                }
                // Points: Attack (peak), Decay + Sustain, Sustain, Release.
                node(at: g.p1, help: "Attack: drag left/right") { loc in
                    change { $0.attack = g.time(dx: loc.x - g.p0.x, max: ModEnvelope.attackRange.upperBound) }
                }
                node(at: g.p2, help: "Decay (left/right) and Sustain (up/down)") { loc in
                    change {
                        $0.decay = g.time(dx: loc.x - g.p1.x, max: ModEnvelope.decayRange.upperBound)
                        $0.sustain = g.level(y: loc.y)
                    }
                }
                node(at: g.p3, help: "Sustain: drag up/down") { loc in change { $0.sustain = g.level(y: loc.y) } }
                node(at: g.p4, help: "Release: drag left/right") { loc in
                    change { $0.release = g.time(dx: loc.x - g.p3.x, max: ModEnvelope.releaseRange.upperBound) }
                }
                // Bend handles, mid-segment.
                bend(at: g.mid(0), value: env.attackCurve, sign: 1) { v in change { $0.attackCurve = v } }
                bend(at: g.mid(1), value: env.decayCurve, sign: -1) { v in change { $0.decayCurve = v } }
                bend(at: g.mid(2), value: env.releaseCurve, sign: -1) { v in change { $0.releaseCurve = v } }
            }
            .coordinateSpace(name: "envelope")
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Envelope curve")
    }

    private func node(at p: CGPoint, help: String, drag: @escaping (CGPoint) -> Void) -> some View {
        Circle().fill(color).overlay(Circle().strokeBorder(Color.primary.opacity(0.7), lineWidth: 1.5))
            .frame(width: 11, height: 11)
            .contentShape(Rectangle().inset(by: -6))
            .position(p)
            .help(help)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("envelope")).onChanged { drag($0.location) })
    }

    /// Up/down bends the segment; `sign` makes "up" mean "bulge up" for rising and falling parts.
    private func bend(at p: CGPoint, value: Float, sign: Float, set: @escaping (Float) -> Void) -> some View {
        Circle().strokeBorder(color, lineWidth: 1.5).background(Circle().fill(Color(nsColor: .windowBackgroundColor)))
            .frame(width: 9, height: 9)
            .contentShape(Rectangle().inset(by: -6))
            .position(p)
            .help("Drag up/down to bend this part of the curve")
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    if bendStart == nil { bendStart = value }
                    let next = (bendStart ?? 0) + sign * Float(-v.translation.height) / 50
                    set(min(max((next * 100).rounded() / 100, -1), 1))
                }
                .onEnded { _ in bendStart = nil })
    }
}

/// Where everything sits in the editor.
private struct Geometry {
    let env: ModEnvelope
    let size: CGSize
    let pad: CGFloat

    var slot: CGFloat { (size.width - pad * 2) / 4 }
    func x(_ t: Float, max: Float) -> CGFloat { CGFloat((min(t, max) / max).squareRoot()) * slot }
    func time(dx: CGFloat, max: Float) -> Float {
        let f = Float(min(Swift.max(dx / slot, 0), 1))
        return ((f * f * max) * 1000).rounded() / 1000
    }
    func y(_ level: Float) -> CGFloat { pad + (1 - CGFloat(level)) * (size.height - pad * 2) }
    func level(y: CGFloat) -> Float { Float(min(Swift.max(1 - (y - pad) / (size.height - pad * 2), 0), 1)) }

    var p0: CGPoint { CGPoint(x: pad, y: y(0)) }
    var p1: CGPoint { CGPoint(x: p0.x + x(env.attack, max: ModEnvelope.attackRange.upperBound), y: y(1)) }
    var p2: CGPoint { CGPoint(x: p1.x + x(env.decay, max: ModEnvelope.decayRange.upperBound), y: y(env.sustain)) }
    var p3: CGPoint { CGPoint(x: p2.x + slot, y: y(env.sustain)) }
    var p4: CGPoint { CGPoint(x: p3.x + x(env.release, max: ModEnvelope.releaseRange.upperBound), y: y(0)) }

    /// Segment `i` (attack, decay, release) as (start, end, from level, to level, bend).
    private func segment(_ i: Int) -> (CGPoint, CGPoint, Float, Float, Float) {
        switch i {
        case 0: return (p0, p1, 0, 1, env.attackCurve)
        case 1: return (p1, p2, 1, env.sustain, env.decayCurve)
        default: return (p3, p4, env.sustain, 0, env.releaseCurve)
        }
    }

    private func point(_ i: Int, _ p: Float) -> CGPoint {
        let (a, b, l0, l1, c) = segment(i)
        let level = l0 + (l1 - l0) * ModEnvelope.bend(p, c)
        return CGPoint(x: a.x + (b.x - a.x) * CGFloat(p), y: y(level))
    }

    func mid(_ i: Int) -> CGPoint { point(i, 0.5) }

    func path() -> Path {
        var path = Path()
        path.move(to: p0)
        for i in 0..<3 {
            if i == 2 { path.addLine(to: p3) }
            for k in 1...32 { path.addLine(to: point(i, Float(k) / 32)) }
        }
        return path
    }
}
