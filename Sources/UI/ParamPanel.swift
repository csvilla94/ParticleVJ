import SwiftUI

/// Builds a control for every registered parameter. Controls only talk to the registry.
struct ParamPanel: View {
    @EnvironmentObject private var registry: ParameterRegistry
    @EnvironmentObject private var modMatrix: ModMatrix

    /// Sections shown here; `video.*` parameters live in the source panel.
    static let groups: [(id: String, title: String)] = [
        ("particles", "Particles"),
        ("cloud", "Living cloud"),
        ("depth", "Depth (3D)"),
        ("camera", "Camera"),
        ("color", "Color"),
        ("output", "Output"),
        ("test", "Test signal"),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                PresetPanel()
                Divider()
                ForEach(Self.groups, id: \.id) { group in
                    Text(group.title).font(.headline)
                    ForEach(ParameterRegistry.definitions.filter { $0.id.group == group.id && isVisible($0.id) }) { param in
                        Group {
                            // Only a modulated slider follows the live stats (30× a second);
                            // the panel itself doesn't, so it isn't rebuilt on every refresh.
                            if isModulated(param.id) {
                                LiveParamControl(param: param, value: registry.binding(for: param.id))
                            } else {
                                ParamControl(param: param, value: registry.binding(for: param.id))
                            }
                        }
                        .disabled(!isActive(param.id))
                            .contextMenu { if param.modulatable { modulateMenu(param) } }
                    }
                    if group.id == "output" {
                        SyphonNameField()
                    }
                    if group.id == "depth", registry.value(.depthSource) == Float(DepthSourceAI.rawValue) {
                        AIDepthStatus()
                    }
                }
                Button("Reset all") { registry.resetAll() }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func isModulated(_ id: ParamID) -> Bool {
        modMatrix.routes.contains { $0.target == id && $0.enabled }
    }

    /// Right-click → Modulate with → a source: adds a route at +25 % of the range.
    @ViewBuilder private func modulateMenu(_ param: Parameter) -> some View {
        Menu("Modulate with") {
            ForEach(ModSource.allCases, id: \.self) { source in
                Button(source.label) {
                    modMatrix.add(ModRoute(source: source, target: param.id, depth: ModRoute.defaultDepth(for: source)))
                }
            }
        }
        let existing = modMatrix.routes(targeting: param.id)
        if !existing.isEmpty {
            Button("Remove \(existing.count == 1 ? "its route" : "its \(existing.count) routes")") {
                existing.forEach { modMatrix.remove($0.id) }
            }
        }
    }

    /// Custom width/height only show when Resolution is Custom.
    private func isVisible(_ id: ParamID) -> Bool {
        switch id {
        case .outputCustomWidth, .outputCustomHeight:
            return registry.value(.outputResolution) == OutputResolution.custom.rawValue
        default: return true
        }
    }

    /// Palette mapping and blend only matter once a palette is chosen.
    private func isActive(_ id: ParamID) -> Bool {
        switch id {
        case .colorMapping, .colorPreservation: return registry.value(.colorPalette) >= 0.5
        case .depthSmoothing: return registry.value(.depthSource) == Float(DepthSourceAI.rawValue)
        case .particleEdgeStrength: return registry.value(.particleEdge) > 0
        case .cameraLFORate: return registry.value(.cameraLFOSync) < 0.5
        case .cameraLFODivision: return registry.value(.cameraLFOSync) >= 0.5
        case .cloudLife, .cloudVariance, .cloudFade, .cloudTurbulence, .cloudTurbulenceSize, .cloudTurbulenceSpeed:
            return registry.value(.cloudEnabled) >= 0.5
        default: return true
        }
    }
}

extension ParameterRegistry {
    func binding(for id: ParamID) -> Binding<Float> {
        Binding(get: { self.value(id) }, set: { self.set(id, $0) })
    }
}

/// One clickable palette: a swatch drawn from the same stops baked into the GPU texture.
private struct PaletteTile: View {
    let option: ParamChoice
    let selected: Bool
    let action: () -> Void

    private var palette: Palette? {
        let i = Int(option.value) - 1
        return HalloweenPalettes.all.indices.contains(i) ? HalloweenPalettes.all[i] : nil
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(palette.map { AnyShapeStyle(LinearGradient(gradient: $0.gradient,
                                                                     startPoint: .leading, endPoint: .trailing)) }
                          ?? AnyShapeStyle(Color.secondary.opacity(0.25)))
                    .frame(height: 16)
                    .overlay {
                        if palette == nil { Text("Clip").font(.caption2).foregroundStyle(.secondary) }
                    }
                Text(option.label).font(.caption).lineLimit(1)
            }
            .padding(4)
            .background(RoundedRectangle(cornerRadius: 5)
                .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(option.label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// What the AI depth model is doing, from the render loop's stats.
private struct AIDepthStatus: View {
    @EnvironmentObject private var live: LiveStats

    var body: some View {
        let s = live.stats
        Group {
            switch s.depthState {
            case .none, .idle?, .loading?:
                Text("Loading the depth model…").foregroundStyle(.secondary)
            case .ready?:
                Text(s.depthInUse
                     ? String(format: "AI depth: %.0f maps/s, %.0f ms each (Neural Engine)",
                              s.depthMapsPerSecond, s.depthLatencyMs)
                     : "AI depth: waiting for the first result")
                    .foregroundStyle(.secondary)
            case .missing?:
                Text("Depth model not installed. Run Tools/fetch-depth-model.sh, then rebuild. Using brightness meanwhile.")
                    .foregroundStyle(.orange)
            case .failed(let message)?:
                Text("Depth model failed: \(message). Using brightness.").foregroundStyle(.orange)
            }
        }
        .font(.caption)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Edits the Syphon server name; applied with Return or Apply (renaming re-creates the server).
private struct SyphonNameField: View {
    @EnvironmentObject private var state: AppState
    @State private var draft = ""

    private var changed: Bool {
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && name != state.syphonName
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Syphon name")
            HStack {
                TextField("Syphon name", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .onSubmit { state.renameSyphon(to: draft) }
                Button("Apply") { state.renameSyphon(to: draft) }
                    .disabled(!changed)
            }
            if changed {
                Text("Resolume will need the new source picked under Sources → Syphon.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .onAppear { draft = state.syphonName }
        .onChange(of: state.syphonName) { _, name in draft = name }
    }
}

/// A slider an audio route is moving: shows its live value from the render loop's stats.
private struct LiveParamControl: View {
    let param: Parameter
    @Binding var value: Float
    @EnvironmentObject private var live: LiveStats

    var body: some View {
        let i = ParameterRegistry.index(of: param.id)
        let offset = live.stats.modulation.indices.contains(i) ? live.stats.modulation[i] : 0
        ParamControl(param: param, value: $value, modulated: param.sanitize(value + offset))
    }
}

struct ParamControl: View {
    let param: Parameter
    @Binding var value: Float
    /// Where audio modulation has it right now (nil: not modulated).
    var modulated: Float? = nil

    var body: some View {
        switch param.kind {
        case .continuous:
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(param.name)
                    if modulated != nil {
                        Image(systemName: "waveform").font(.caption).foregroundStyle(Color.accentColor)
                            .accessibilityLabel("Modulated by audio")
                    }
                    Spacer()
                    if let modulated {
                        Text("\(formatted(value)) → ").monospacedDigit().foregroundStyle(.secondary)
                            + Text(formatted(modulated)).monospacedDigit().foregroundStyle(Color.accentColor)
                    } else {
                        Text(formatted(value)).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                Slider(value: $value, in: param.range)
                if let modulated {
                    // The live (modulated) position, under the slider.
                    GeometryReader { geo in
                        let span = param.range.upperBound - param.range.lowerBound
                        let f = CGFloat((modulated - param.range.lowerBound) / max(span, 1e-6))
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.secondary.opacity(0.15))
                            Capsule().fill(Color.accentColor).frame(width: max(3, geo.size.width * f))
                        }
                    }
                    .frame(height: 3)
                    .accessibilityHidden(true)
                }
            }
        case .integer:
            HStack {
                Text(param.name)
                Spacer()
                TextField(param.name, value: Binding(get: { Int(value) }, set: { value = Float($0) }),
                          format: .number.grouping(.never))
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .labelsHidden()
                    .frame(width: 80)
                Text(param.unit.rawValue).foregroundStyle(.secondary)
            }
        case .toggle:
            Toggle(param.name, isOn: Binding(get: { value >= 0.5 }, set: { value = $0 ? 1 : 0 }))
        case .choice(let options) where param.id == .colorPalette:
            VStack(alignment: .leading, spacing: 6) {
                Text(param.name)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                          spacing: 8) {
                    ForEach(options, id: \.self) { option in
                        PaletteTile(option: option, selected: Int(value.rounded()) == Int(option.value)) {
                            value = option.value
                        }
                    }
                }
            }
        case .choice(let options) where options.count > 4:
            // Long lists (e.g. beat divisions) as a menu: a segmented control that wide would
            // push the whole panel past its edge.
            HStack {
                Text(param.name)
                Spacer()
                Picker(param.name, selection: $value) {
                    ForEach(options, id: \.self) { option in
                        Text(option.label).tag(option.value)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
        case .choice(let options):
            VStack(alignment: .leading, spacing: 4) {
                Text(param.name)
                Picker(param.name, selection: $value) {
                    ForEach(options, id: \.self) { option in
                        Text(option.label).tag(option.value)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
        }
    }

    private func formatted(_ value: Float) -> String {
        let unit = param.unit.rawValue
        let span = param.range.upperBound - param.range.lowerBound
        let number = param.range.upperBound >= 10_000
            ? Int(value).formatted()
            : String(format: span >= 20 ? "%.0f" : "%.2f", value)
        return number + (unit.isEmpty ? "" : " \(unit)")
    }
}
