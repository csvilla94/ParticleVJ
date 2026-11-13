import SwiftUI

/// Left panel, below Audio: the mod matrix, one card per source (owner request): the source's
/// live view (LFO scope with its shape / rate / sync, or the audio signal) and a row for every
/// parameter it drives, with that route's depth, curve and smoothing. Routes also start from a
/// slider's right-click menu and from cables in the node view.
struct ModulationPanel: View {
    @EnvironmentObject private var modMatrix: ModMatrix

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
                            Button(source.label) { modMatrix.add(Self.newRoute(source)) }
                        }
                    }
                    Section("LFOs") {
                        ForEach(ModSource.lfoSources, id: \.self) { source in
                            Button(source.label) { modMatrix.add(Self.newRoute(source)) }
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

    static func newRoute(_ source: ModSource, target: ParamID? = nil) -> ModRoute {
        ModRoute(source: source, target: target ?? defaultTarget(for: source),
                 depth: ModRoute.defaultDepth(for: source), smoothing: source.isBipolar ? 0 : 0.05)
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
                                    Button(p.name) { modMatrix.add(ModulationPanel.newRoute(source, target: p.id)) }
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

            HStack(spacing: 6) {
                Slider(value: Binding(get: { route.depth }, set: { v in update { $0.depth = v } }),
                       in: ModRoute.depthRange)
                    .help("How far it can move the control: right pushes up, left pushes down")
                Text(amountText).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .frame(minWidth: 62, alignment: .trailing)
            }

            // Where the control can go: the full range, the slider (white tick), the reach
            // (colored band) and where it is now (dot).
            let base = registry.value(route.target)
            let reach = route.reach(base: base, param: param)
            RouteRangeBar(param: param, base: base, reach: reach, color: ModGraphView.color(route.source))
                .frame(height: 10)
            Text(reachText(base: base, reach: reach))
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)

            HStack(spacing: 6) {
                Picker("Curve", selection: Binding(get: { route.curve }, set: { v in update { $0.curve = v } })) {
                    ForEach(ModCurve.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .help("Lin: as is. Exp: only strong signals move it. Log: small signals already move it. S: eases both ends.")
                Picker("Amount", selection: Binding(get: { route.relative }, set: { v in update { $0.relative = v } })) {
                    Text("Fixed").tag(false)
                    Text("× Value").tag(true)
                }
                .labelsHidden()
                .fixedSize()
                .help("Fixed: moves by a set share of the control's whole range. × Value: moves by a share of where the slider sits, so raising the slider widens the range.")
                Spacer()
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

    /// The slider's amount: "+25 % of range" (Fixed) or "× 1.25" (× Value; LFOs "× 0.75–1.25").
    private var amountText: String {
        if route.relative {
            let d = route.depth
            return route.source.isBipolar
                ? String(format: "× %.2f–%.2f", max(0, 1 - abs(d)), 1 + abs(d))
                : String(format: "× %.2f", max(0, 1 + d))
        }
        return String(format: "%@%.0f%% of range", route.source.isBipolar ? "±" : (route.depth < 0 ? "−" : "+"),
                      abs(route.depth) * 100)
    }

    /// "0.30 → 0.55" (audio: from the slider toward the far end) or "0.25 ↔ 0.35" (LFO).
    private func reachText(base: Float, reach: ClosedRange<Float>) -> String {
        if route.source.isBipolar {
            return "\(format(reach.lowerBound)) ↔ \(format(reach.upperBound))"
        }
        let far = route.depth >= 0 ? reach.upperBound : reach.lowerBound
        return "\(format(base)) → \(format(far))"
    }

    private func format(_ v: Float) -> String {
        let span = param.range.upperBound - param.range.lowerBound
        let unit = param.unit.rawValue
        return (span >= 20 ? String(format: "%.0f", v) : String(format: "%.2f", v)) + (unit.isEmpty ? "" : " \(unit)")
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
