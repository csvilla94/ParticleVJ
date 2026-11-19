import SwiftUI

/// Left panel, below Audio: the mod matrix, one card per source (owner request): the source's
/// live view (LFO scope with its shape / rate / sync, or the audio signal) and a row for every
/// parameter it drives, with that route's depth, curve and smoothing. Routes also start from a
/// slider's right-click menu and from cables in the node view.
struct ModulationPanel: View {
    @EnvironmentObject private var modMatrix: ModMatrix
    @EnvironmentObject private var registry: ParameterRegistry

    /// Sources with at least one route, in a fixed order (audio, then LFOs).
    private var activeSources: [ModSource] {
        ModSource.allCases.filter { source in modMatrix.routes.contains { $0.source == source } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                OpenGraphLink()
                Spacer()
                Menu {
                    Section("Audio") {
                        ForEach(ModSource.audioSources, id: \.self) { source in
                            Button(source.label) { modMatrix.add(Self.newRoute(source, registry: registry)) }
                        }
                    }
                    Section("LFOs") {
                        ForEach(ModSource.lfoSources, id: \.self) { source in
                            Button(source.label) { modMatrix.add(Self.newRoute(source, registry: registry)) }
                        }
                    }
                } label: {
                    Label("Add", systemImage: "plus")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel("Add a source")
            }

            if modMatrix.routes.isEmpty {
                Text("Nothing is modulated yet. Add a source here, or right-click a slider on the right and choose Modulate with.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ForEach(activeSources, id: \.self) { source in
                SourceCard(source: source)
            }

            if modMatrix.routes.count > 1 {
                Button("Remove all modulation", role: .destructive) { modMatrix.removeAll() }
                    .font(.caption)
            }
        }
    }

    static func newRoute(_ source: ModSource, target: ParamID? = nil, registry: ParameterRegistry) -> ModRoute {
        let id = target ?? defaultTarget(for: source)
        return ModRoute.range(source, target: id, base: registry.value(id))
    }

    /// A starting target that reads well for each source: hits punch the depth, levels move
    /// the camera.
    private static func defaultTarget(for source: ModSource) -> ParamID {
        switch source {
        case .lowHit: return .depthAmount
        case .midHit: return .particleExposure
        case .highHit: return .particleSize
        case .lowLevel: return .cameraDistance
        case .midLevel: return .cameraYaw
        case .highLevel: return .depthNoise
        case .beat: return .particleExposure
        case .lfo1: return .cameraRoll
        case .lfo2: return .depthAmount
        case .lfo3: return .particleSize
        case .lfo4: return .colorPreservation
        }
    }
}

/// One source and everything it modulates.
private struct SourceCard: View {
    let source: ModSource
    @EnvironmentObject private var modMatrix: ModMatrix
    @EnvironmentObject private var registry: ParameterRegistry

    private var routes: [ModRoute] { modMatrix.routes.filter { $0.source == source } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(ModGraphView.color(source)).frame(width: 9, height: 9)
                Text(source.label).font(.callout.weight(.semibold))
                Spacer()
                Menu {
                    ForEach(ParamPanel.groups, id: \.id) { group in
                        let params = ParameterRegistry.definitions.filter { $0.modulatable && $0.id.group == group.id }
                        if !params.isEmpty {
                            Section(group.title) {
                                ForEach(params) { p in
                                    Button(p.name) { modMatrix.add(ModulationPanel.newRoute(source, target: p.id, registry: registry)) }
                                }
                            }
                        }
                    }
                } label: {
                    Label("Target", systemImage: "plus")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Modulate another parameter with \(source.label)")
                Button {
                    routes.forEach { modMatrix.remove($0.id) }
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help("Stop \(source.label) modulating anything")
                .accessibilityLabel("Remove \(source.label) and its targets")
            }

            if let i = source.lfoIndex {
                LiveLFOScope(index: i).frame(height: 22)
                LFOSettings(index: i)
            } else {
                LiveSourceMeter(source: source).frame(height: 6)
            }

            ForEach(routes) { route in
                Divider()
                TargetRow(route: route)
            }
        }
        .font(.callout)
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(ModGraphView.color(source).opacity(0.35)))
    }
}

/// One parameter a source drives: on/off, target, depth, curve and smoothing.
private struct TargetRow: View {
    let route: ModRoute
    @EnvironmentObject private var modMatrix: ModMatrix
    @EnvironmentObject private var registry: ParameterRegistry

    private var param: Parameter { ParameterRegistry.definition(route.target) }

    private func update(_ change: @escaping (inout ModRoute) -> Void) {
        modMatrix.update(route.id, change)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Toggle("On", isOn: Binding(get: { route.enabled }, set: { v in update { $0.enabled = v } }))
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .help("Turn this target on or off")
                Picker("Target", selection: Binding(get: { route.target }, set: { v in update { $0.target = v } })) {
                    ForEach(ParamPanel.groups, id: \.id) { group in
                        let params = ParameterRegistry.definitions.filter { $0.modulatable && $0.id.group == group.id }
                        if !params.isEmpty {
                            Section(group.title) {
                                ForEach(params) { Text($0.name).tag($0.id) }
                            }
                        }
                    }
                }
                .labelsHidden()
                Button {
                    modMatrix.remove(route.id)
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Remove \(param.name)")
            }

            // The range: From (the control's own slider, where it rests) → To (where the
            // music takes it), the colored band, and where it is now (dot).
            let base = registry.value(route.target)
            let reach = route.reach(base: base, param: param)
            RouteRangeEditor(route: route, param: param, base: base, reach: reach)

            Toggle("Envelope (ADSR)", isOn: Binding(get: { route.envelope != nil },
                                                    set: { on in update { $0.envelope = on ? ModEnvelope() : nil } }))
                .toggleStyle(.checkbox)
                .font(.caption)
                .help("The source triggers an attack / decay / sustain / release curve, and the curve moves the control from From to To.")
            if route.envelope != nil {
                EnvelopeEditor(route: route)
            }

            if route.envelope == nil {
            HStack(spacing: 6) {
                Picker("Curve", selection: Binding(get: { route.curve }, set: { v in update { $0.curve = v } })) {
                    ForEach(ModCurve.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .help("Lin: as is. Exp: only strong signals move it. Log: small signals already move it. S: eases both ends.")
                Spacer()
            }
            }
            HStack(spacing: 6) {
                Text("Smooth").font(.caption).foregroundStyle(.secondary)
                Slider(value: Binding(get: { route.smoothing }, set: { v in update { $0.smoothing = v } }),
                       in: ModRoute.smoothingRange)
                Text(String(format: "%.2f s", route.smoothing)).font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .opacity(route.enabled ? 1 : 0.55)
    }

}

/// An LFO's Shape, beat Sync, and Rate or division. They belong to the LFO, so every target
/// in its card moves together.
private struct LFOSettings: View {
    let index: Int
    @EnvironmentObject private var registry: ParameterRegistry

    private var synced: Bool { registry.value(LFOBank.syncID(index)) >= 0.5 }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Picker("Shape", selection: registry.binding(for: LFOBank.shapeID(index))) {
                    ForEach(LFOShape.allCases, id: \.self) { Text($0.label).tag($0.rawValue) }
                }
                .labelsHidden()
                .fixedSize()
                Spacer()
                Toggle("Sync to beat", isOn: Binding(get: { synced },
                                                     set: { registry.set(LFOBank.syncID(index), $0 ? 1 : 0) }))
                    .toggleStyle(.checkbox)
                    .help("Lock LFO \(index + 1) to the tempo: one cycle per division")
            }
            HStack(spacing: 6) {
                if synced {
                    Text("Every").foregroundStyle(.secondary)
                    Picker("Every", selection: registry.binding(for: LFOBank.divisionID(index))) {
                        ForEach(BeatDivision.choices, id: \.self) { Text($0.label).tag($0.value) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    Spacer()
                } else {
                    Text("Rate").foregroundStyle(.secondary)
                    Slider(value: registry.binding(for: LFOBank.rateID(index)), in: 0.01...10)
                    Text(String(format: "%.2f Hz", registry.value(LFOBank.rateID(index))))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// An LFO's motion (only this small view follows the live stats).
private struct LiveLFOScope: View {
    let index: Int
    @EnvironmentObject private var live: LiveStats
    @EnvironmentObject private var registry: ParameterRegistry

    var body: some View {
        LFOScope(shape: LFOShape(rawValue: registry.value(LFOBank.shapeID(index))) ?? .sine,
                 position: live.stats.lfoCyclePositions[index], value: live.stats.lfos[index],
                 color: ModGraphView.color(ModSource.lfoSources[index]))
    }
}

/// An audio source's live value (level, hits or beat), 0…1.
private struct LiveSourceMeter: View {
    let source: ModSource
    @EnvironmentObject private var live: LiveStats

    var body: some View {
        let value = source.value(ModInputs(bands: live.stats.bands, lfos: live.stats.lfos, beat: live.stats.tempo.beatPulse))
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.2))
                Capsule().fill(ModGraphView.color(source)).frame(width: geo.size.width * CGFloat(min(max(value, 0), 1)))
            }
        }
        .accessibilityHidden(true)
    }
}

private struct OpenGraphLink: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button {
            openWindow(id: ModGraphView.windowID)
        } label: {
            Label("Open node view", systemImage: "point.3.connected.trianglepath.dotted")
        }
        .help("Wire sources to parameters with cables (⇧⌘G)")
    }
}

/// One route's reach on its target: the full range as a track, the colored band it can move
/// through, a white tick at the slider's value, and (live) where the control is now.
private struct RouteRangeBar: View {
    let param: Parameter
    let base: Float
    let reach: ClosedRange<Float>
    let color: Color

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let x = { (v: Float) -> CGFloat in CGFloat(param.normalized(v)) * w }
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.2)).frame(height: 4)
                Capsule().fill(color.opacity(0.55))
                    .frame(width: max(x(reach.upperBound) - x(reach.lowerBound), 2), height: 6)
                    .offset(x: x(reach.lowerBound))
                Rectangle().fill(Color.primary).frame(width: 2, height: 10).offset(x: x(base) - 1)
                LiveRouteDot(param: param, base: base, color: color, width: w)
            }
            .frame(height: 10)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Modulation range")
    }
}

/// Where the modulated control is right now (only this follows the live stats).
private struct LiveRouteDot: View {
    let param: Parameter
    let base: Float
    let color: Color
    let width: CGFloat
    @EnvironmentObject private var live: LiveStats

    var body: some View {
        let i = ParameterRegistry.index(of: param.id)
        let offsets = live.stats.modulation
        let now = min(max(base + (i < offsets.count ? offsets[i] : 0), param.range.lowerBound), param.range.upperBound)
        Circle().fill(color).overlay(Circle().strokeBorder(Color.black.opacity(0.4)))
            .frame(width: 8, height: 8)
            .offset(x: CGFloat(param.normalized(now)) * width - 4)
    }
}

/// A route's range, editable: From (the control's own slider), To, Swap, Intensity, and the
/// bar showing the band it moves through. Shared by the panel and the node view.
struct RouteRangeEditor: View {
    let route: ModRoute
    let param: Parameter
    let base: Float
    let reach: ClosedRange<Float>
    var compact = false
    @EnvironmentObject private var modMatrix: ModMatrix
    @EnvironmentObject private var registry: ParameterRegistry

    private var span: Float { param.range.upperBound - param.range.lowerBound }
    private func value(_ n: Float) -> Float { param.range.lowerBound + n * span }
    private var from: Float { param.normalized(base) }
    private var to: Float { param.normalized(route.toValue(base: base, param: param)) }

    /// Moving To makes an old-style route a range (From stays the slider).
    private func setTo(_ n: Float) {
        modMatrix.update(route.id) { $0.top = (n * 100).rounded() / 100 }
    }

    /// From is the control itself: moving it moves the slider on the right too (undoable).
    private func setFrom(_ n: Float) { registry.set(route.target, value((n * 100).rounded() / 100)) }

    /// 50 % → 0 % becomes 0 % → 50 %: the slider takes To's value and To takes the slider's.
    private func swap() {
        let (f, t) = (from, to)
        modMatrix.update(route.id) { $0.top = f }
        registry.set(route.target, value(t))
    }

    var body: some View {
        let color = ModGraphView.color(route.source)
        if compact {
            HStack(spacing: 8) {
                endSlider("From", from, setFrom, width: 90)
                swapButton
                endSlider("To", to, setTo, width: 90)
                intensitySlider(width: 70)
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                endSlider("From", from, setFrom, width: nil)
                    .help("Where it rests when the music is quiet. This is the control's own slider.")
                endSlider("To", to, setTo, width: nil)
                    .help("Where the music takes it at full. Lower than From makes the music push it down.")
                RouteRangeBar(param: param, base: base, reach: reach, color: color)
                    .frame(height: 10)
                HStack(spacing: 6) {
                    Text(summary).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Spacer()
                    swapButton
                }
                intensitySlider(width: nil)
            }
        }
    }

    private var swapButton: some View {
        Button(action: swap) { Image(systemName: "arrow.left.arrow.right") }
            .buttonStyle(.borderless)
            .help("Turn the range around (\(pct(from)) → \(pct(to)) becomes \(pct(to)) → \(pct(from)))")
            .accessibilityLabel("Swap From and To")
    }

    private func endSlider(_ label: String, _ n: Float, _ set: @escaping (Float) -> Void, width: CGFloat?) -> some View {
        HStack(spacing: 6) {
            Text(label).font(.caption).foregroundStyle(.secondary).frame(width: 34, alignment: .leading)
            Slider(value: Binding(get: { Double(n) }, set: { set(Float($0)) }), in: 0...1)
                .frame(width: width)
            Text(pct(n)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .frame(width: 36, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label) \(pct(n))")
    }

    private func intensitySlider(width: CGFloat?) -> some View {
        HStack(spacing: 6) {
            Text("Intensity").font(.caption).foregroundStyle(.secondary)
            Slider(value: Binding(get: { Double(route.intensity) },
                                  set: { v in modMatrix.update(route.id) { $0.intensity = (Float(v) * 10).rounded() / 10 } }),
                   in: Double(ModRoute.intensityRange.lowerBound)...Double(ModRoute.intensityRange.upperBound))
                .frame(width: width)
            Text(String(format: "×%.1f", route.intensity)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .frame(width: 34, alignment: .trailing)
        }
        .help("Multiplies the music before it's mapped onto the range, so quieter parts already reach To. The range never goes past To.")
    }

    /// "0 % → 50 %  (0.00 → 0.60)", or for an old-style LFO "±10 % around 30 %".
    private var summary: String {
        if !route.isRange, route.source.isBipolar {
            return "\(pct(param.normalized(reach.lowerBound))) ↔ \(pct(param.normalized(reach.upperBound)))  (old style)"
        }
        return "\(pct(from)) → \(pct(to))  (\(format(base)) → \(format(route.toValue(base: base, param: param))))"
    }

    private func pct(_ n: Float) -> String { String(format: "%.0f%%", n * 100) }

    private func format(_ v: Float) -> String {
        let unit = param.unit.rawValue
        return (span >= 20 ? String(format: "%.0f", v) : String(format: "%.2f", v)) + (unit.isEmpty ? "" : " \(unit)")
    }
}
