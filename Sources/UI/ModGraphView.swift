import SwiftUI

/// Node view of the mod matrix (its own window). Band follower nodes on the left output their
/// level (envelope) and hits; parameter nodes on the right take them in. Drag from an output
/// onto a parameter to add a route; each cable has a depth pill (drag up/down for depth, click
/// to edit). It edits the same routes as the Modulation list.
struct ModGraphView: View {
    static let windowID = "modgraph"
    // The window doesn't follow the live stats itself; only its live parts do (cables, meters,
    // scopes, parameter values), so it isn't rebuilt 30× a second.
    var body: some View { ModGraphContent() }

    /// Cable / port color: the band's, or one per LFO.
    static func color(_ source: ModSource) -> Color {
        if let band = source.band { return color(band) }
        if source == .beat { return .yellow }
        return [Color.purple, .pink, .indigo, .mint][source.lfoIndex ?? 0]
    }

    static func color(_ band: AudioBand) -> Color {
        switch band {
        case .low: return .orange
        case .mid: return .green
        case .high: return .cyan
        }
    }
}

/// The graph itself, given the live stats (separate so it can be rendered in tests).
struct ModGraphContent: View {
    /// False lays the graph out without a scroll view (offscreen rendering in tests can't draw one).
    var scrolls = true
    @EnvironmentObject private var modMatrix: ModMatrix
    @EnvironmentObject private var registry: ParameterRegistry

    /// Parameter nodes shown without a route yet (added from "Add parameter").
    @AppStorage("modgraph.parameters") private var extraParametersRaw = ""
    @State private var dragging: (source: ModSource, point: CGPoint)?
    @State private var hoverTarget: ParamID?
    @State private var selected: UUID?
    @State private var pillDragStart: (id: UUID, depth: Float)?

    private enum Layout {
        static let margin: CGFloat = 24
        static let top: CGFloat = 20
        static let sourceWidth: CGFloat = 180
        static let sourceHeight: CGFloat = 76
        static let sourceGap: CGFloat = 18
        static let lfoHeight: CGFloat = 64
        static let lfoGap: CGFloat = 10
        static let beatHeight: CGFloat = 50
        static let paramWidth: CGFloat = 230
        static let paramHeight: CGFloat = 54
        /// Extra height for the scope of LFOs feeding a parameter.
        static let paramScopeHeight: CGFloat = 30
        static let paramGap: CGFloat = 10
        static let port: CGFloat = 12
    }

    private var extraParameters: [ParamID] {
        extraParametersRaw.split(separator: ",").compactMap { ParamID(rawValue: String($0)) }
    }

    /// Route targets and added parameters, in registry order.
    private var parameterNodes: [ParamID] {
        let shown = Set(modMatrix.routes.map(\.target)).union(extraParameters)
        return ParameterRegistry.definitions.map(\.id).filter { shown.contains($0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            Group {
                if scrolls {
                    ScrollView {
                        GeometryReader { geo in graph(width: geo.size.width) }
                            .frame(height: contentHeight)
                    }
                } else {
                    GeometryReader { geo in graph(width: geo.size.width) }
                        .frame(height: contentHeight)
                }
            }
            .background(Color(nsColor: .underPageBackgroundColor))
            if let id = selected, let route = modMatrix.routes.first(where: { $0.id == id }) {
                Divider()
                RouteInspector(route: route) { selected = nil }
            }
        }
        .frame(minWidth: 640, minHeight: 420)
        .onChange(of: modMatrix.routes) { _, routes in
            if let id = selected, !routes.contains(where: { $0.id == id }) { selected = nil }
        }
    }

    private var contentHeight: CGFloat {
        let sources = beatTop + Layout.beatHeight + Layout.top
        let params = Layout.top * 2 + parameterNodes.reduce(0) { $0 + paramHeight($1) + Layout.paramGap }
            + Layout.paramHeight + Layout.paramGap
        return max(sources, params)
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack(spacing: 12) {
            Text("Drag from a band's level or hits, or an LFO, onto a parameter. Each cable is a range, From (the slider) → To: drag its pill up or down to move To; click it for more.")
                .font(.caption).foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer()
            Menu {
                ForEach(ParamPanel.groups, id: \.id) { group in
                    let params = ParameterRegistry.definitions.filter {
                        $0.modulatable && $0.id.group == group.id && !parameterNodes.contains($0.id)
                    }
                    if !params.isEmpty {
                        Section(group.title) {
                            ForEach(params) { p in
                                Button(p.name) { extraParametersRaw = (extraParameters + [p.id]).map(\.rawValue).joined(separator: ",") }
                            }
                        }
                    }
                }
            } label: {
                Label("Add parameter", systemImage: "plus")
            }
            .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    // MARK: Geometry

    private func paramX(_ width: CGFloat) -> CGFloat {
        max(width - Layout.margin - Layout.paramWidth, Layout.margin + Layout.sourceWidth + 160)
    }

    private func sourceOrigin(_ band: AudioBand) -> CGPoint {
        CGPoint(x: Layout.margin, y: Layout.top + CGFloat(band.rawValue) * (Layout.sourceHeight + Layout.sourceGap))
    }

    /// LFO nodes sit under the three band nodes.
    private var lfoTop: CGFloat { Layout.top + 3 * (Layout.sourceHeight + Layout.sourceGap) + 6 }

    private var beatTop: CGFloat { lfoTop + CGFloat(LFOBank.count) * (Layout.lfoHeight + Layout.lfoGap) + 6 }

    private func lfoOrigin(_ i: Int) -> CGPoint {
        CGPoint(x: Layout.margin, y: lfoTop + CGFloat(i) * (Layout.lfoHeight + Layout.lfoGap))
    }

    /// Output port centers: a band's level, then hits; an LFO's single output.
    private func outputPort(_ source: ModSource) -> CGPoint {
        if let band = source.band {
            let o = sourceOrigin(band)
            return CGPoint(x: o.x + Layout.sourceWidth, y: o.y + (source.isHit ? 57 : 38))
        }
        if source == .beat {
            return CGPoint(x: Layout.margin + Layout.sourceWidth, y: beatTop + Layout.beatHeight / 2)
        }
        let o = lfoOrigin(source.lfoIndex ?? 0)
        return CGPoint(x: o.x + Layout.sourceWidth, y: o.y + Layout.lfoHeight / 2)
    }

    /// Taller when LFOs feed it (room for their scope).
    private func paramHeight(_ id: ParamID) -> CGFloat {
        modMatrix.routes(targeting: id).contains { $0.source.isBipolar }
            ? Layout.paramHeight + Layout.paramScopeHeight : Layout.paramHeight
    }

    private func paramOrigin(_ index: Int, width: CGFloat) -> CGPoint {
        let above = parameterNodes.prefix(index).reduce(0) { $0 + paramHeight($1) + Layout.paramGap }
        return CGPoint(x: paramX(width), y: Layout.top + above)
    }

    private func inputPort(_ id: ParamID, width: CGFloat) -> CGPoint? {
        guard let i = parameterNodes.firstIndex(of: id) else { return nil }
        let o = paramOrigin(i, width: width)
        return CGPoint(x: o.x, y: o.y + paramHeight(id) / 2)
    }

    /// The parameter node under `point`, if any (generous: the whole node plus a margin).
    private func parameter(at point: CGPoint, width: CGFloat) -> ParamID? {
        for (i, id) in parameterNodes.enumerated() {
            let o = paramOrigin(i, width: width)
            let frame = CGRect(x: o.x - 30, y: o.y - 4, width: Layout.paramWidth + 34, height: paramHeight(id) + 8)
            if frame.contains(point) { return id }
        }
        return nil
    }

    private static func cable(from a: CGPoint, to b: CGPoint) -> Path {
        var path = Path()
        path.move(to: a)
        let dx = max(abs(b.x - a.x) * 0.5, 40)
        path.addCurve(to: b, control1: CGPoint(x: a.x + dx, y: a.y), control2: CGPoint(x: b.x - dx, y: b.y))
        return path
    }

    /// Point on the cable at t (cubic Bézier with the same control points as `cable`).
    private static func point(on a: CGPoint, _ b: CGPoint, t: CGFloat) -> CGPoint {
        let dx = max(abs(b.x - a.x) * 0.5, 40)
        let c1 = CGPoint(x: a.x + dx, y: a.y), c2 = CGPoint(x: b.x - dx, y: b.y)
        let u = 1 - t
        let x = u * u * u * a.x + 3 * u * u * t * c1.x + 3 * u * t * t * c2.x + t * t * t * b.x
        let y = u * u * u * a.y + 3 * u * u * t * c1.y + 3 * u * t * t * c2.y + t * t * t * b.y
        return CGPoint(x: x, y: y)
    }

    private static func color(_ band: AudioBand) -> Color { ModGraphView.color(band) }
    private static func color(_ source: ModSource) -> Color { ModGraphView.color(source) }

    // MARK: Graph

    private func graph(width: CGFloat) -> some View {
        // Pills sit toward the parameter end, where cables have separated (in the middle they
        // all cross). Cables into the same parameter stagger their pills along the cable.
        var seen: [ParamID: Int] = [:]
        let pills: [(route: ModRoute, at: CGPoint)] = modMatrix.routes.compactMap { route in
            guard let end = inputPort(route.target, width: width) else { return nil }
            let n = seen[route.target, default: 0]
            seen[route.target] = n + 1
            let t = max(0.82 - CGFloat(n) * 0.16, 0.3)
            return (route, Self.point(on: outputPort(route.source), end, t: t))
        }

        return ZStack(alignment: .topLeading) {
            CableLayer(cables: modMatrix.routes.compactMap { route in
                inputPort(route.target, width: width).map { CableLayer.Cable(route: route, from: outputPort(route.source), to: $0) }
            }, selected: selected)
            .contentShape(Rectangle())
            .onTapGesture { selected = nil }

            Canvas { context, _ in
                if let dragging {
                    let end = hoverTarget.flatMap { inputPort($0, width: width) } ?? dragging.point
                    context.stroke(Self.cable(from: outputPort(dragging.source), to: end),
                                   with: .color(Self.color(dragging.source)),
                                   style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [6, 4]))
                }
            }
            .allowsHitTesting(false)

            ForEach(AudioBand.allCases, id: \.rawValue) { band in
                LiveSourceNode(band: band, width: Layout.sourceWidth, height: Layout.sourceHeight)
                    .offset(x: sourceOrigin(band).x, y: sourceOrigin(band).y)
                ForEach([ModSource.level(band), ModSource.hits(band)], id: \.self) { source in
                    sourcePort(source, width: width)
                }
            }

            ForEach(0..<LFOBank.count, id: \.self) { i in
                let source = ModSource.lfoSources[i]
                LiveLFONode(index: i, shape: LFOShape(rawValue: registry.value(LFOBank.shapeID(i))) ?? .sine,
                        rate: registry.value(LFOBank.rateID(i)), color: Self.color(source),
                        width: Layout.sourceWidth, height: Layout.lfoHeight)
                    .offset(x: lfoOrigin(i).x, y: lfoOrigin(i).y)
                sourcePort(source, width: width)
            }

            LiveBeatNode(width: Layout.sourceWidth, height: Layout.beatHeight)
                .offset(x: Layout.margin, y: beatTop)
            sourcePort(.beat, width: width)

            ForEach(Array(parameterNodes.enumerated()), id: \.element) { i, id in
                LiveParamNode(param: ParameterRegistry.definition(id), highlighted: hoverTarget == id,
                              width: Layout.paramWidth, height: paramHeight(id)) {
                    modMatrix.routes(targeting: id).forEach { modMatrix.remove($0.id) }
                    extraParametersRaw = extraParameters.filter { $0 != id }.map(\.rawValue).joined(separator: ",")
                }
                .offset(x: paramOrigin(i, width: width).x, y: paramOrigin(i, width: width).y)
                port(color: .secondary, filled: !modMatrix.routes(targeting: id).isEmpty)
                    .offset(x: paramOrigin(i, width: width).x - Layout.port / 2,
                            y: paramOrigin(i, width: width).y + paramHeight(id) / 2 - Layout.port / 2)
                    .allowsHitTesting(false)
            }

            if parameterNodes.isEmpty {
                Text("Drag a band's output here, onto a parameter.\nAdd parameters with + Add parameter.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .frame(width: Layout.paramWidth)
                    .offset(x: paramX(width), y: Layout.top + 20)
            }

            ForEach(pills, id: \.route.id) { pill in
                DepthPill(route: pill.route, label: pillLabel(pill.route), selected: pill.route.id == selected)
                    .position(pill.at)
                    .onTapGesture { selected = pill.route.id }
                    .gesture(DragGesture(minimumDistance: 3)
                        .onChanged { v in
                            // Up/down moves To (an old-style cable becomes a range).
                            let to = toNormalized(pill.route)
                            if pillDragStart?.id != pill.route.id { pillDragStart = (pill.route.id, to) }
                            let start = pillDragStart?.depth ?? to
                            let top = ((start - Float(v.translation.height) / 200) * 100).rounded() / 100
                            modMatrix.update(pill.route.id) { $0.top = min(max(top, 0), 1) }
                            selected = pill.route.id
                        }
                        .onEnded { _ in pillDragStart = nil })
            }
        }
        .coordinateSpace(name: "graph")
        .frame(width: width, height: contentHeight, alignment: .topLeading)
    }

    private func toNormalized(_ route: ModRoute) -> Float {
        let param = ParameterRegistry.definition(route.target)
        return param.normalized(route.toValue(base: registry.value(route.target), param: param))
    }

    /// "0→50%" (From → To as shares of the control's range), "×2" when Intensity is up; old-style
    /// cables keep "+25%".
    private func pillLabel(_ route: ModRoute) -> String {
        let param = ParameterRegistry.definition(route.target)
        let gain = (route.intensity > 1.05 ? String(format: " ×%.1f", route.intensity) : "")
            + (route.envelope != nil ? " ADSR" : "")
        guard route.isRange else { return String(format: "%+.0f%%", route.depth * 100) + gain }
        let from = param.normalized(registry.value(route.target))
        return String(format: "%.0f→%.0f%%", from * 100, toNormalized(route) * 100) + gain
    }

    /// An output port you drag from to wire `source` to a parameter.
    private func sourcePort(_ source: ModSource, width: CGFloat) -> some View {
        port(color: Self.color(source), filled: modMatrix.routes.contains { $0.source == source })
            .offset(x: outputPort(source).x - Layout.port / 2, y: outputPort(source).y - Layout.port / 2)
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("graph"))
                .onChanged { v in
                    dragging = (source, v.location)
                    hoverTarget = parameter(at: v.location, width: width)
                }
                .onEnded { v in
                    if let target = parameter(at: v.location, width: width) {
                        let route = ModRoute.range(source, target: target, base: registry.value(target))
                        modMatrix.add(route)
                        selected = route.id
                    }
                    dragging = nil
                    hoverTarget = nil
                })
            .help("Drag onto a parameter to modulate it with \(source.label)")
            .accessibilityLabel("\(source.label) output")
    }

    private func port(color: Color, filled: Bool) -> some View {
        Circle()
            .fill(filled ? color : Color(nsColor: .windowBackgroundColor))
            .overlay(Circle().strokeBorder(color, lineWidth: 2))
            .frame(width: Layout.port, height: Layout.port)
            .contentShape(Circle().inset(by: -6))
    }
}

/// The cables, drawn in one Canvas that follows the live stats: thicker and brighter with each
/// route's signal.
private struct CableLayer: View {
    struct Cable {
        let route: ModRoute
        let from: CGPoint
        let to: CGPoint
    }

    let cables: [Cable]
    let selected: UUID?
    @EnvironmentObject private var live: LiveStats

    var body: some View {
        let inputs = ModInputs(bands: live.stats.bands, lfos: live.stats.lfos)
        Canvas { context, _ in
            for cable in cables {
                let route = cable.route
                let signal = CGFloat(route.enabled ? abs(route.source.value(inputs)) : 0)
                let color = ModGraphView.color(route.source)
                var path = Path()
                path.move(to: cable.from)
                let dx = max(abs(cable.to.x - cable.from.x) * 0.5, 40)
                path.addCurve(to: cable.to, control1: CGPoint(x: cable.from.x + dx, y: cable.from.y),
                              control2: CGPoint(x: cable.to.x - dx, y: cable.to.y))
                context.stroke(path, with: .color(color.opacity(route.enabled ? 0.35 + 0.65 * signal : 0.25)),
                               style: StrokeStyle(lineWidth: (route.id == selected ? 3 : 1.5) + 4 * signal,
                                                  lineCap: .round, dash: route.enabled ? [] : [5, 5]))
            }
        }
    }
}

private struct LiveSourceNode: View {
    let band: AudioBand
    let width: CGFloat
    let height: CGFloat
    @EnvironmentObject private var live: LiveStats

    var body: some View { SourceNode(band: band, bands: live.stats.bands, width: width, height: height) }
}

private struct LiveLFONode: View {
    let index: Int
    let shape: LFOShape
    let rate: Float
    let color: Color
    let width: CGFloat
    let height: CGFloat
    @EnvironmentObject private var live: LiveStats

    var body: some View {
        LFONode(index: index, value: live.stats.lfos[index], position: live.stats.lfoCyclePositions[index],
                shape: shape, rate: rate, color: color, width: width, height: height)
    }
}

/// A parameter node with its live value and the scopes of LFOs feeding it.
private struct LiveParamNode: View {
    let param: Parameter
    let highlighted: Bool
    let width: CGFloat
    let height: CGFloat
    let remove: () -> Void
    @EnvironmentObject private var live: LiveStats
    @EnvironmentObject private var registry: ParameterRegistry
    @EnvironmentObject private var modMatrix: ModMatrix

    var body: some View {
        let i = ParameterRegistry.index(of: param.id)
        let offset = live.stats.modulation.indices.contains(i) ? live.stats.modulation[i] : 0
        let base = registry.value(param.id)
        let traces: [LFOTrace] = modMatrix.routes(targeting: param.id).compactMap { route in
            guard let l = route.source.lfoIndex else { return nil }
            return LFOTrace(shape: LFOShape(rawValue: registry.value(LFOBank.shapeID(l))) ?? .sine,
                            position: live.stats.lfoCyclePositions[l], value: live.stats.lfos[l],
                            color: ModGraphView.color(route.source),
                            flipped: route.isRange ? route.toValue(base: base, param: param) < base : route.depth < 0,
                            enabled: route.enabled)
        }
        ParamNode(param: param, live: param.sanitize(base + offset), base: base, highlighted: highlighted,
                  traces: traces, width: width, height: height, remove: remove)
    }
}

private extension ModSource {
    static func level(_ band: AudioBand) -> ModSource { [.lowLevel, .midLevel, .highLevel][band.rawValue] }
    static func hits(_ band: AudioBand) -> ModSource { [.lowHit, .midHit, .highHit][band.rawValue] }
}

/// A band follower: live level bar and hit light, with level and hits outputs on its right.
private struct SourceNode: View {
    let band: AudioBand
    let bands: AudioBands
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        let i = band.rawValue
        let color = ModGraphView.color(band)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(band.name).font(.headline)
                Spacer()
                Text(bands.decibels[i] > -100 ? String(format: "%.0f dB", bands.decibels[i]) : "–")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                Text("Level").font(.caption).frame(width: 34, alignment: .leading)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.secondary.opacity(0.2))
                        Capsule().fill(color).frame(width: geo.size.width * CGFloat(min(max(bands.level[i], 0), 1)))
                    }
                }
                .frame(height: 6)
            }
            HStack(spacing: 6) {
                Text("Hits").font(.caption).frame(width: 34, alignment: .leading)
                Circle().fill(color.opacity(Double(min(max(bands.transient[i], 0), 1))))
                    .overlay(Circle().strokeBorder(color.opacity(0.5)))
                    .frame(width: 10, height: 10)
                Spacer()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(width: width, height: height, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(color.opacity(0.6)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(band.name) band follower")
    }
}

/// A modulated parameter: its set value and where audio has it now.
private struct ParamNode: View {
    let param: Parameter
    let live: Float
    let base: Float
    let highlighted: Bool
    /// LFOs feeding this parameter (empty: no scope).
    let traces: [LFOTrace]
    let width: CGFloat
    let height: CGFloat
    let remove: () -> Void

    private func fraction(_ v: Float) -> CGFloat {
        let span = param.range.upperBound - param.range.lowerBound
        return CGFloat((v - param.range.lowerBound) / max(span, 1e-6))
    }

    private func text(_ v: Float) -> String {
        let span = param.range.upperBound - param.range.lowerBound
        return String(format: span >= 20 ? "%.0f" : "%.2f", v) + (param.unit.rawValue.isEmpty ? "" : " \(param.unit.rawValue)")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(param.name).font(.callout.weight(.semibold))
                Text(param.id.group.capitalized).font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Text(text(live)).font(.caption.monospacedDigit()).foregroundStyle(Color.accentColor)
                Button(action: remove) { Image(systemName: "xmark") }
                    .buttonStyle(.borderless).font(.caption)
                    .help("Remove this parameter and its cables")
                    .accessibilityLabel("Remove \(param.name)")
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.2))
                    Capsule().fill(Color.accentColor).frame(width: max(3, geo.size.width * fraction(live)))
                    Rectangle().fill(Color.primary).frame(width: 2)
                        .offset(x: geo.size.width * fraction(base) - 1)
                }
            }
            .frame(height: 6)
            if !traces.isEmpty {
                LFOScope(traces: traces).frame(height: 22)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(width: width, height: height, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8)
            .strokeBorder(highlighted ? Color.accentColor : Color.secondary.opacity(0.4), lineWidth: highlighted ? 2 : 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(param.name), now \(text(live)), set to \(text(base))")
    }
}

/// The route's depth on its cable: drag up/down to change, click to edit.
private struct DepthPill: View {
    let route: ModRoute
    let label: String
    let selected: Bool

    var body: some View {
        Text(label)
            .font(.caption.monospacedDigit().weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color(nsColor: .windowBackgroundColor)))
            .overlay(Capsule().strokeBorder(ModGraphView.color(route.source), lineWidth: selected ? 2.5 : 1.5))
            .opacity(route.enabled ? 1 : 0.5)
            .help("\(route.source.label) → \(ParameterRegistry.definition(route.target).name). From → To: where the control rests → where the music takes it. Drag up/down to move To; click for more.")
            .accessibilityLabel("\(route.source.label) to \(ParameterRegistry.definition(route.target).name), \(label)")
    }
}

/// Bottom bar for the selected cable.
private struct RouteInspector: View {
    let route: ModRoute
    let close: () -> Void
    @EnvironmentObject private var modMatrix: ModMatrix
    @EnvironmentObject private var registry: ParameterRegistry
    @State private var editingEnvelope = false

    private func update(_ change: @escaping (inout ModRoute) -> Void) { modMatrix.update(route.id, change) }

    var body: some View {
        HStack(spacing: 14) {
            Toggle("On", isOn: Binding(get: { route.enabled }, set: { v in update { $0.enabled = v } }))
                .toggleStyle(.checkbox)
            Text("\(route.source.label) → \(ParameterRegistry.definition(route.target).name)")
                .fontWeight(.semibold).lineLimit(1)
            let param = ParameterRegistry.definition(route.target)
            let base = registry.value(route.target)
            RouteRangeEditor(route: route, param: param, base: base,
                             reach: route.reach(base: base, param: param), compact: true)
            Toggle("ADSR", isOn: Binding(get: { route.envelope != nil },
                                         set: { on in update { $0.envelope = on ? ModEnvelope() : nil } }))
                .toggleStyle(.checkbox)
            if route.envelope != nil {
                Button("Edit curve…") { editingEnvelope = true }
                    .popover(isPresented: $editingEnvelope) {
                        EnvelopeEditor(route: route).padding(12).frame(width: 360)
                            .environmentObject(modMatrix)
                    }
            } else {
                Picker("Curve", selection: Binding(get: { route.curve }, set: { v in update { $0.curve = v } })) {
                    ForEach(ModCurve.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            HStack(spacing: 6) {
                Text("Smoothing")
                Slider(value: Binding(get: { route.smoothing }, set: { v in update { $0.smoothing = v } }),
                       in: ModRoute.smoothingRange)
                    .frame(minWidth: 80)
                Text(String(format: "%.2f s", route.smoothing)).monospacedDigit().frame(width: 44, alignment: .trailing)
            }
            Button(role: .destructive) { modMatrix.remove(route.id) } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .accessibilityLabel("Delete this cable")
            Button(action: close) { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.borderless).foregroundStyle(.secondary)
                .accessibilityLabel("Close")
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

/// An LFO: name, shape and rate, and a scope of its live motion.
private struct LFONode: View {
    let index: Int
    let value: Float
    let position: Float
    let shape: LFOShape
    let rate: Float
    let color: Color
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("LFO \(index + 1)").font(.headline)
                Spacer()
                Text("\(shape.label) · \(String(format: rate < 1 ? "%.2f" : "%.1f", rate)) Hz")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            LFOScope(shape: shape, position: position, value: value, color: color).frame(height: 24)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(width: width, height: height, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(color.opacity(0.6)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("LFO \(index + 1), \(shape.label), \(String(format: "%.2f", rate)) hertz")
    }
}

/// The tempo's beat: BPM and a light that flashes on every beat; its output is the Beat pulse.
private struct LiveBeatNode: View {
    let width: CGFloat
    let height: CGFloat
    @EnvironmentObject private var live: LiveStats

    var body: some View {
        let tempo = live.stats.tempo
        HStack(spacing: 8) {
            Text("Beat").font(.headline)
            Spacer()
            Text(tempo.bpm > 0 ? String(format: "%.1f BPM", tempo.bpm) : "no tempo")
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            Circle().fill(Color.yellow.opacity(0.15 + 0.85 * Double(tempo.beatPulse)))
                .overlay(Circle().strokeBorder(Color.yellow.opacity(0.6)))
                .frame(width: 12, height: 12)
        }
        .padding(.horizontal, 10)
        .frame(width: width, height: height)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.yellow.opacity(0.6)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tempo.bpm > 0 ? String(format: "Beat, %.0f BPM", tempo.bpm) : "Beat, no tempo")
    }
}
