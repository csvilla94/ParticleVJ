import SwiftUI

/// Left panel, below Audio: the mod matrix. Each route is a card: source → target, depth,
/// curve and smoothing. Routes also start from a slider's right-click menu.
struct ModulationPanel: View {
    @EnvironmentObject private var modMatrix: ModMatrix

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Modulation").font(.headline)
                Spacer()
                Menu {
                    Section("Audio") {
                        ForEach(ModSource.audioSources, id: \.self) { source in
                            Button(source.label) {
                                modMatrix.add(ModRoute(source: source, target: Self.defaultTarget(for: source)))
                            }
                        }
                    }
                    Section("LFOs") {
                        ForEach(ModSource.lfoSources, id: \.self) { source in
                            Button(source.label) {
                                modMatrix.add(ModRoute(source: source, target: Self.defaultTarget(for: source),
                                                       depth: 0.05, smoothing: 0))
                            }
                        }
                    }
                } label: {
                    Label("Add", systemImage: "plus")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel("Add route")
            }

            OpenGraphLink()

            if modMatrix.routes.isEmpty {
                Text("Nothing is modulated yet. Add a route here, or right-click a slider on the right and choose Modulate with.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ForEach(modMatrix.routes) { route in
                RouteCard(route: route)
            }

            LFOSection()

            if modMatrix.routes.count > 1 {
                Button("Remove all routes", role: .destructive) { modMatrix.removeAll() }
                    .font(.caption)
            }
        }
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
        case .lfo1: return .cameraRoll
        case .lfo2: return .depthAmount
        case .lfo3: return .particleSize
        case .lfo4: return .colorPreservation
        }
    }
}

private struct RouteCard: View {
    let route: ModRoute
    @EnvironmentObject private var modMatrix: ModMatrix

    private var param: Parameter { ParameterRegistry.definition(route.target) }

    private func update(_ change: @escaping (inout ModRoute) -> Void) {
        modMatrix.update(route.id, change)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Toggle("On", isOn: Binding(get: { route.enabled }, set: { v in update { $0.enabled = v } }))
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .help("Turn this route on or off")
                Picker("From", selection: Binding(get: { route.source }, set: { v in update { $0.source = v } })) {
                    ForEach(ModSource.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .labelsHidden()
                Button {
                    modMatrix.remove(route.id)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Remove route")
            }

            HStack(spacing: 6) {
                Image(systemName: "arrow.turn.down.right").foregroundStyle(.secondary)
                Picker("To", selection: Binding(get: { route.target }, set: { v in update { $0.target = v } })) {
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
            }

            if route.source.lfoIndex != nil {
                LiveRouteScope(route: route).frame(height: 22)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("Depth")
                    Spacer()
                    Text(depthText).monospacedDigit().foregroundStyle(.secondary)
                }
                Slider(value: Binding(get: { route.depth }, set: { v in update { $0.depth = v } }),
                       in: ModRoute.depthRange)
            }

            Picker("Curve", selection: Binding(get: { route.curve }, set: { v in update { $0.curve = v } })) {
                ForEach(ModCurve.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .help("Lin: as is. Exp: only strong signals move it. Log: small signals already move it. S: eases both ends.")

            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("Smoothing")
                    Spacer()
                    Text(String(format: "%.2f s", route.smoothing)).monospacedDigit().foregroundStyle(.secondary)
                }
                Slider(value: Binding(get: { route.smoothing }, set: { v in update { $0.smoothing = v } }),
                       in: ModRoute.smoothingRange)
            }
        }
        .font(.callout)
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08)))
        .opacity(route.enabled ? 1 : 0.55)
    }

    /// "+25 % · up to +45°": depth as a share of the range, and in the target's units.
    private var depthText: String {
        let span = param.range.upperBound - param.range.lowerBound
        let amount = route.depth * span
        let unit = param.unit.rawValue
        let units = span >= 20 ? String(format: "%+.0f", amount) : String(format: "%+.2f", amount)
        return String(format: "%+.0f %%", route.depth * 100) + " · up to " + units + (unit.isEmpty ? "" : " \(unit)")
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
        .help("Wire bands to parameters with cables (⇧⌘G)")
    }
}

/// The four LFOs: a live scope each, plus Shape and Rate. Use one by picking "LFO n" as a
/// route's source (Add, a slider's right-click menu, or a cable in the node view).
private struct LFOSection: View {
    @EnvironmentObject private var registry: ParameterRegistry

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("LFOs").font(.subheadline.weight(.semibold))
            ForEach(0..<LFOBank.count, id: \.self) { i in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text("LFO \(i + 1)").font(.callout.weight(.medium))
                            .foregroundStyle(ModGraphView.color(ModSource.lfoSources[i]))
                            .frame(width: 46, alignment: .leading)
                        LiveLFOScope(index: i, shape: LFOShape(rawValue: registry.value(LFOBank.shapeID(i))) ?? .sine)
                            .frame(height: 22)
                        Picker("Shape", selection: registry.binding(for: LFOBank.shapeID(i))) {
                            ForEach(LFOShape.allCases, id: \.self) { Text($0.label).tag($0.rawValue) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    HStack(spacing: 6) {
                        Slider(value: registry.binding(for: LFOBank.rateID(i)), in: 0.01...10)
                        Text(String(format: "%.2f Hz", registry.value(LFOBank.rateID(i))))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            .frame(width: 56, alignment: .trailing)
                    }
                }
            }
        }
        .font(.callout)
    }
}

/// Only this small view follows the live stats (see LFOScope).
private struct LiveLFOScope: View {
    let index: Int
    let shape: LFOShape
    @EnvironmentObject private var live: LiveStats

    var body: some View {
        LFOScope(shape: shape, position: live.stats.lfoCyclePositions[index], value: live.stats.lfos[index],
                 color: ModGraphView.color(ModSource.lfoSources[index]))
    }
}

/// An LFO route's scope: the LFO as it moves this target (flipped for a negative depth).
private struct LiveRouteScope: View {
    let route: ModRoute
    @EnvironmentObject private var live: LiveStats
    @EnvironmentObject private var registry: ParameterRegistry

    var body: some View {
        let i = route.source.lfoIndex ?? 0
        LFOScope(traces: [LFOTrace(shape: LFOShape(rawValue: registry.value(LFOBank.shapeID(i))) ?? .sine,
                                   position: live.stats.lfoCyclePositions[i], value: live.stats.lfos[i],
                                   color: ModGraphView.color(route.source), flipped: route.depth < 0,
                                   enabled: route.enabled)])
    }
}
