import AppKit
import SwiftUI

/// Builds a control for every registered parameter. Controls only talk to the registry.
struct ParamPanel: View {
    @EnvironmentObject private var registry: ParameterRegistry
    @EnvironmentObject private var modMatrix: ModMatrix
    @EnvironmentObject private var randomizer: LookRandomizer
    @EnvironmentObject private var midi: MIDIController
    /// Search (owner request, 2026-11-12): filters the panel to the matching controls.
    @State private var query = ""

    /// Sections shown here; `video.*` parameters live in the source panel.
    static let groups: [(id: String, title: String)] = [
        ("particles", "Particles"),
        ("cloud", "Living cloud"),
        ("depth", "Depth (3D)"),
        ("layers", "Depth layers"),
        ("person", "Person cut-out"),
        ("camera", "Camera"),
        ("color", "Color"),
        ("flicker", "Flicker"),
        ("light", "Cone light"),
        ("trails", "Trails"),
        ("tilt", "Tilt-shift"),
        ("mask", "Image mask"),
        ("background", "Background"),
        ("bloom", "Bloom"),
        ("film", "Film"),
        ("atmos", "Atmosphere"),
        ("governor", "Quality"),
        ("show", "Show"),
        ("output", "Output"),
        ("test", "Test signal"),
    ]

    /// The section title a parameter's group shows under (its id prefix if not in this panel).
    static func groupTitle(_ id: ParamID) -> String {
        groups.first { $0.id == id.group }?.title ?? id.group.capitalized
    }

    /// The boxes in this panel, in order. Every parameter of the groups above appears in
    /// exactly one (ParamPanelLayoutTests checks it).
    static let sections: [(title: String, ids: [ParamID])] = [
        // Panic controls first, where they're quickest to reach (⌘B, ⌘F, ⌘0).
        ("Show", [.flickerBlackout, .showFreeze, .particleMix]),
        ("Particles", [.particleCount, .particleSize, .particleShape, .particleCubeSpin, .particleOpacity,
                       .particleExposure, .particleFill]),
        ("Image", [.particleBrightness, .particleContrast, .particleSaturation, .particleSampling, .particleThreshold,
                   .particleSoftness, .particleEdge, .particleEdgeStrength, .particleEdgeOpacity, .particleEdgeColor,
                   .particleEdgeHue, .particleEdgeSaturation, .particleEdgeBrightness]),
        ("Motion", [.particleFidelity, .particleDisplacement, .particleDelay, .particleEdgeTrails, .particleEdgeTrailLength,
                    .particleEdgeTrailSensitivity]),
        ("Living cloud", [.cloudEnabled, .cloudLife, .cloudVariance, .cloudFade, .cloudTurbulence,
                          .cloudTurbulenceSize, .cloudTurbulenceSpeed]),
        ("Depth (3D)", [.depthSource, .depthAmount, .depthNoise, .depthNoiseScale, .depthNoiseSpeed, .depthSmoothing]),
        ("Depth layers", [.layersEnabled, .layersShow, .layersFar, .layersNear, .layersSoftness,
                          .layersFrontSize, .layersFrontLight, .layersFrontMotion, .layersFrontPush,
                          .layersMidSize, .layersMidLight, .layersMidMotion, .layersMidPush,
                          .layersBackSize, .layersBackLight, .layersBackMotion, .layersBackPush]),
        ("Person cut-out", [.personMode, .personAmount, .personQuality, .personSmoothing]),
        ("Cone light", [.lightEnabled, .lightIntensity, .lightAmbient, .lightAngle, .lightSoftness,
                        .lightX, .lightY, .lightZ]),
        ("Camera", [.cameraTurntable, .cameraYaw, .cameraPitch, .cameraRoll, .cameraDistance, .cameraFOV, .cameraPanX, .cameraPanY]),
        ("Orbit", [.cameraLFODepth, .cameraLFORate, .cameraLFOSync, .cameraLFODivision, .cameraLFOShape, .cameraLFOPhase]),
        ("Color", [.colorPalette, .colorMapping, .colorPreservation, .colorCycle, .colorCycleMinutes, .colorCycleFade]),
        ("Flicker", [.flickerEnabled, .flickerStyle, .flickerAmount, .flickerSpeed, .flickerShadows, .flickerWarmth]),
        ("Trails", [.trailsAmount, .trailsDecay, .trailsBlur, .trailsMode, .trailsHalfRes]),
        ("Bloom", [.bloomAmount, .bloomThreshold, .bloomRadius]),
        ("Tilt-shift", [.tiltBlur, .tiltPosition, .tiltWidth]),
        ("Image mask", [.maskAmount, .maskScale, .maskSpeed]),
        ("Background", [.backgroundBrightness, .backgroundHue, .backgroundSaturation]),
        ("Film", [.filmGrain, .filmGrainSize, .filmScratches, .filmSpecks]),
        ("Atmosphere", [.atmosAmount, .atmosStyle, .atmosSpeed, .atmosSize]),
        ("Quality", [.governorEnabled]),
        ("Output", [.outputMode, .outputFit, .outputResolution, .outputCustomWidth, .outputCustomHeight,
                    .outputTargetFPS, .outputAlpha]),
        ("Test signal", [.testPattern, .testHueSpeed, .testBrightness]),
    ]

    /// Every box in this panel, for ⌘-click collapse / expand all.
    static let boxTitles = ["Presets"] + sections.map(\.title)

    /// Boxes and the controls in them that match `query`: a box whose title matches shows all
    /// its controls, otherwise only the controls whose name (or menu choices) match.
    static func matches(_ query: String) -> [(title: String, ids: [ParamID])] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return sections }
        func hit(_ text: String) -> Bool { words.allSatisfy { text.lowercased().contains($0) } }
        return sections.compactMap { section in
            if hit(section.title) { return section }
            let ids = section.ids.filter { id in
                let p = ParameterRegistry.definition(id)
                if hit(p.name) || hit(section.title + " " + p.name) { return true }
                if case .choice(let options) = p.kind { return options.contains { hit($0.label) } }
                return false
            }
            return ids.isEmpty ? nil : (section.title, ids)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            SearchField(text: $query)
                .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 2)
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                panel
            } else {
                results
            }
        }
    }

    /// The matching controls, each box open whatever its collapsed state.
    private var results: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                let found = Self.matches(query)
                if found.isEmpty {
                    Text("No controls match “\(query)”.").font(.callout).foregroundStyle(.secondary)
                }
                ForEach(found, id: \.title) { section in
                    VStack(alignment: .leading, spacing: 12) {
                        Text(section.title).font(.headline)
                        ForEach(section.ids.filter(isVisible), id: \.self) { id in
                            row(ParameterRegistry.definition(id))
                        }
                        if section.ids.contains(.particleEdgeColor) { EdgeColorExtras() }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondary.opacity(0.2)))
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var panel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                PanelBox(title: "Presets", group: Self.boxTitles) { PresetPanel(showsTitle: false) }
                ForEach(Self.sections, id: \.title) { section in
                    PanelBox(title: section.title, group: Self.boxTitles,
                             randomize: Randomizer.hasRules(section.ids) ? { randomizer.randomize(section.ids) } : nil) {
                        ForEach(section.ids.filter(isVisible), id: \.self) { id in
                            row(ParameterRegistry.definition(id))
                        }
                        if section.title == "Particles", registry.value(.particleShape) == Float(SpriteShapeCube.rawValue) {
                            Text("Cubes cost about twice as much to draw as round or square particles (1M at 4K ≈ 8.5 ms). Around 250k at Size 5, or 60k at Size 14, keeps plenty of headroom and shows the cubes better.")
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if section.title == "Image" { EdgeColorExtras() }
                        if section.title == "Person cut-out", registry.value(.personMode) != Float(PersonModeOff.rawValue) {
                            PersonStatus()
                        }
                        if section.title == "Show" {
                            SafePresetStatus()
                        }
                        if section.title == "Quality" {
                            QualityStatus()
                        }
                        if section.title == "Color", registry.value(.colorCycle) >= 0.5 {
                            PaletteCycleStatus()
                        }
                        if section.title == "Output" {
                            SyphonNameField()
                            FullscreenOutputControls()
                        }
                        if section.title == "Depth (3D)", registry.value(.depthSource) == Float(DepthSourceAI.rawValue) {
                            AIDepthStatus()
                        }
                        if section.title == "Depth layers", registry.value(.layersEnabled) >= 0.5,
                           registry.value(.depthSource) != Float(DepthSourceAI.rawValue) {
                            AIDepthStatus()
                        }
                    }
                }
                Button("Reset all") { registry.resetAll() }
                    .padding(.top, 4)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func row(_ param: Parameter) -> some View {
        Group {
            // Only a modulated slider follows the live stats (30× a second); the panel
            // itself doesn't, so it isn't rebuilt on every refresh.
            if isModulated(param.id) {
                LiveParamControl(param: param, value: registry.binding(for: param.id))
            } else {
                ParamControl(param: param, value: registry.binding(for: param.id))
            }
        }
        .disabled(!isActive(param.id))
        .overlay {
            // Waiting for a MIDI control to assign to this one.
            if midi.learning == .parameter(param.id) {
                RoundedRectangle(cornerRadius: 4).strokeBorder(Color.accentColor, lineWidth: 2).padding(-3)
            }
        }
        .contextMenu {
            if param.modulatable { modulateMenu(param) }
            MIDILearnMenu(target: .parameter(param.id))
        }
    }

    private func isModulated(_ id: ParamID) -> Bool {
        modMatrix.routes.contains { $0.target == id && $0.enabled }
    }

    /// Right-click → Modulate with → a source: adds a range from the slider a quarter of the way up.
    @ViewBuilder private func modulateMenu(_ param: Parameter) -> some View {
        Menu("Modulate with") {
            ForEach(ModSource.allCases, id: \.self) { source in
                Button(source.label) {
                    modMatrix.add(ModRoute.range(source, target: param.id, base: registry.value(param.id)))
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
        case .particleEdgeHue, .particleEdgeSaturation, .particleEdgeBrightness:
            return registry.value(.particleEdgeColor).rounded() == EdgeColor.custom.rawValue
        default: return true
        }
    }

    /// Palette mapping and blend only matter once a palette is chosen.
    private func isActive(_ id: ParamID) -> Bool {
        switch id {
        case .colorMapping, .colorPreservation:
            return registry.value(.colorPalette) >= 0.5 || registry.value(.colorCycle) >= 0.5
        case .colorCycleMinutes, .colorCycleFade: return registry.value(.colorCycle) >= 0.5
        case .depthSmoothing:
            return registry.value(.depthSource) == Float(DepthSourceAI.rawValue) || registry.value(.layersEnabled) >= 0.5
        case _ where id.group == "layers" && id != .layersEnabled: return registry.value(.layersEnabled) >= 0.5
        case .particleEdgeStrength, .particleEdgeColor, .particleEdgeHue, .particleEdgeSaturation, .particleEdgeBrightness:
            return registry.value(.particleEdge) > 0 || registry.value(.particleEdgeOpacity) > 0
        case .bloomThreshold, .bloomRadius: return registry.value(.bloomAmount) > 0
        case .trailsDecay, .trailsBlur, .trailsMode, .trailsHalfRes: return registry.value(.trailsAmount) > 0
        case .particleEdgeTrailLength, .particleEdgeTrailSensitivity: return registry.value(.particleEdgeTrails) > 0
        case .tiltPosition, .tiltWidth: return registry.value(.tiltBlur) > 0
        case .personAmount, .personQuality, .personSmoothing:
            return registry.value(.personMode) != Float(PersonModeOff.rawValue)
        case .particleCubeSpin: return registry.value(.particleShape) == Float(SpriteShapeCube.rawValue)
        case .lightIntensity, .lightAmbient, .lightAngle, .lightSoftness, .lightX, .lightY, .lightZ:
            return registry.value(.lightEnabled) >= 0.5
        case .maskScale, .maskSpeed: return registry.value(.maskAmount) > 0
        case .backgroundHue, .backgroundSaturation: return registry.value(.backgroundBrightness) > 0
        case .filmGrainSize: return registry.value(.filmGrain) > 0
        case .atmosStyle, .atmosSpeed, .atmosSize: return registry.value(.atmosAmount) > 0
        case .flickerStyle, .flickerAmount, .flickerSpeed, .flickerShadows, .flickerWarmth:
            return registry.value(.flickerEnabled) >= 0.5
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

/// Auto quality (M4.4): what's lowered now and the recent changes (live stats only).
/// The panic key's target, and how to set it.
private struct SafePresetStatus: View {
    @EnvironmentObject private var presets: PresetStore

    var body: some View {
        HStack {
            Button("Go to Safe Preset") { presets.goSafe() }
                .help("⌘0: Blackout and Freeze off, and the safe preset at once")
            Spacer()
        }
        Text(presets.safe.map { "Safe preset: \($0). ⌘0 turns Blackout and Freeze off and loads it at once." }
             ?? "No safe preset yet: right-click a preset → Use as Safe Preset. ⌘0 still turns Blackout and Freeze off.")
            .font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Palette cycle: what's showing now and when the next one starts.
private struct PaletteCycleStatus: View {
    @EnvironmentObject private var live: LiveStats

    private static func name(_ palette: Int) -> String {
        palette <= 0 ? HalloweenPalettes.clipColorsLabel
            : HalloweenPalettes.all[min(palette, HalloweenPalettes.all.count) - 1].name
    }

    var body: some View {
        let c = live.stats.paletteCycle
        let wait = Int(c.secondsToNext.rounded(.up))
        Text(c.blend > 0 ? "Fading: \(Self.name(c.current)) → \(Self.name(c.next))"
             : "Now: \(Self.name(c.current)) · next in \(wait / 60):\(String(format: "%02d", wait % 60))")
            .font(.caption).foregroundStyle(.secondary)
            .help("Cycles through Clip colors and every palette in order, starting from the Palette above. Picking a palette starts over from it.")
    }
}

private struct QualityStatus: View {
    @EnvironmentObject private var live: LiveStats
    @EnvironmentObject private var registry: ParameterRegistry

    var body: some View {
        let s = live.stats
        VStack(alignment: .leading, spacing: 4) {
            if registry.value(.governorEnabled) < 0.5 {
                Text("Off: nothing is lowered automatically.").foregroundStyle(.secondary)
            } else if s.qualityLevel == 0 {
                Text("Full quality. If frames drop, Count, then Size, then trails resolution are lowered step by step; after a calm stretch it tries raising them back.")
                    .foregroundStyle(.secondary)
            } else {
                Text("Lowered: " + QualityLevel.ladder[s.qualityLevel].summary).foregroundStyle(.orange)
            }
            ForEach(Array(s.qualityEvents.suffix(4).reversed().enumerated()), id: \.offset) { _, e in
                Text("\(e.time.formatted(date: .omitted, time: .standard))  \(e.lowered ? "↓" : "↑") "
                     + (QualityLevel.ladder[e.level].summary.isEmpty ? "full quality" : QualityLevel.ladder[e.level].summary)
                     + " (\(e.reason))")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.caption)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// What the AI depth model is doing, from the render loop's stats.
/// Person cut-out: whether Vision is producing masks, and how fast.
private struct PersonStatus: View {
    @EnvironmentObject private var live: LiveStats

    var body: some View {
        let s = live.stats
        Group {
            switch s.personState {
            case .failed(let message)?:
                Text("Person detection failed: \(message)").foregroundStyle(.orange)
            case .ready? where s.personMapsPerSecond > 0:
                Text(String(format: "Finding people: %.0f masks/s, %.0f ms each (Apple Vision)",
                            s.personMapsPerSecond, s.personLatencyMs))
                    .foregroundStyle(.secondary)
            default:
                Text("Starting person detection…").foregroundStyle(.secondary)
            }
        }
        .font(.caption)
        .fixedSize(horizontal: false, vertical: true)
    }
}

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
                if param.logScale {
                    Slider(value: Binding(get: { log(max(value, 1e-6)) }, set: { value = exp($0) }),
                           in: log(param.range.lowerBound)...log(param.range.upperBound))
                } else {
                    Slider(value: $value, in: param.range)
                }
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
            // Segmented when the labels fit the column, otherwise a menu: a segmented control
            // never shrinks below its labels, and one too wide pushed the whole panel over the
            // preview and off the window (owner, 2026-12-05).
            ViewThatFits(in: .horizontal) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(param.name)
                    Picker(param.name, selection: $value) {
                        ForEach(options, id: \.self) { option in
                            Text(option.label).tag(option.value)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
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

/// A titled, collapsible box grouping related controls (both side panels). Each box remembers
/// whether it's collapsed between launches, keyed by its title.
struct PanelBox<Content: View>: View {
    let title: String
    /// Every box title in the same panel: ⌘-click (or ⌥-click) a header to collapse or expand
    /// all of them at once (owner request, 2026-10-31).
    let group: [String]
    /// Right-click the title → "Randomize <title>" (M4.2), when set.
    let randomize: (() -> Void)?
    @AppStorage private var collapsed: Bool
    private let content: () -> Content

    init(title: String, group: [String] = [], randomize: (() -> Void)? = nil,
         @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.group = group
        self.randomize = randomize
        self.content = content
        _collapsed = AppStorage(wrappedValue: false, Self.key(title))
    }

    static func key(_ title: String) -> String { "panelBox.collapsed." + title }

    /// Collapses (or expands) this box, or with ⌘ / ⌥ held, every box in its panel.
    private func toggle() {
        let newValue = !collapsed
        let all = !NSEvent.modifierFlags.intersection([.command, .option]).isEmpty && !group.isEmpty
        withAnimation(.easeOut(duration: 0.15)) {
            if all {
                for t in group { UserDefaults.standard.set(newValue, forKey: Self.key(t)) }
            }
            collapsed = newValue
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(action: toggle) {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(collapsed ? 0 : 90))
                        .foregroundStyle(.secondary)
                    Text(title).font(.headline)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityValue(collapsed ? "collapsed" : "expanded")
            .accessibilityHint("Shows or hides these controls")
            .help(group.isEmpty ? "" : "Click to show or hide. ⌘-click to show or hide every box in this panel.")
            .contextMenu {
                if let randomize { Button("Randomize \(title)", action: randomize) }
            }

            if !collapsed {
                content()
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondary.opacity(0.2)))
    }
}

/// The right panel's search box: Esc or the clear button empties it.
private struct SearchField: View {
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search controls", text: $text)
                .textFieldStyle(.plain)
                .focused($focused)
                .onExitCommand { text = ""; focused = false }
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.secondary.opacity(0.12)))
    }
}

/// Under Edge color: a color picker for Custom (it sets Edge hue / saturation / brightness),
/// or the chosen edge palette's dark → light ramp.
private struct EdgeColorExtras: View {
    @EnvironmentObject private var registry: ParameterRegistry

    private var choice: EdgeColor { EdgeColor(rawValue: registry.value(.particleEdgeColor).rounded()) ?? .image }

    var body: some View {
        Group {
            if choice == .custom {
                ColorPicker("Pick edge color", selection: Binding(get: {
                    Color(hue: Double(registry.value(.particleEdgeHue)) / 360,
                          saturation: Double(registry.value(.particleEdgeSaturation)),
                          brightness: Double(registry.value(.particleEdgeBrightness)))
                }, set: { color in
                    guard let c = NSColor(color).usingColorSpace(.sRGB) else { return }
                    var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                    c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
                    registry.set([.particleEdgeHue: Float(h * 360), .particleEdgeSaturation: Float(s),
                                  .particleEdgeBrightness: Float(b)])
                }), supportsOpacity: false)
            } else if let stops = choice.gradient {
                LinearGradient(colors: stops.map { Color(.sRGBLinear, red: Double($0.x), green: Double($0.y), blue: Double($0.z)) },
                               startPoint: .leading, endPoint: .trailing)
                    .frame(height: 10)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                    .help("Darker edges take the left of the ramp, brighter ones the right")
            }
        }
        .disabled(registry.value(.particleEdge) <= 0 && registry.value(.particleEdgeOpacity) <= 0)
    }
}

/// Output box: which screen shows the finished output fullscreen (owner request, 2026-11-19).
private struct FullscreenOutputControls: View {
    @EnvironmentObject private var fullscreen: FullscreenOutput

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Fullscreen on")
                Spacer()
                Picker("Fullscreen on", selection: Binding<CGDirectDisplayID>(
                    get: { fullscreen.showing?.id ?? 0 },
                    set: { id in
                        if let screen = fullscreen.screens.first(where: { $0.id == id }) {
                            fullscreen.show(on: screen)
                        } else {
                            fullscreen.turnOff()
                        }
                    })) {
                    Text("Off").tag(CGDirectDisplayID(0))
                    ForEach(fullscreen.screens) { screen in
                        Text(screen.label).tag(screen.id)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            Text(fullscreen.showing?.isMain == true
                 ? "Covering the main screen: ⇧⌘F (Show → Fullscreen Output) turns it off."
                 : "The final output, the same frame Syphon sends. ⇧⌘F turns it on and off.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { fullscreen.refreshScreens() }
    }
}
