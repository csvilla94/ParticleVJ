import SwiftUI

/// Builds a control for every registered parameter. Controls only talk to the registry.
struct ParamPanel: View {
    @EnvironmentObject private var registry: ParameterRegistry

    /// Sections shown here; `video.*` parameters live in the source panel.
    private static let groups: [(id: String, title: String)] = [
        ("particles", "Particles"),
        ("output", "Output"),
        ("test", "Test signal"),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(Self.groups, id: \.id) { group in
                    Text(group.title).font(.headline)
                    ForEach(ParameterRegistry.definitions.filter { $0.id.group == group.id }) { param in
                        ParamControl(param: param, value: registry.binding(for: param.id))
                    }
                }
                Button("Reset all") { registry.resetAll() }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension ParameterRegistry {
    func binding(for id: ParamID) -> Binding<Float> {
        Binding(get: { self.value(id) }, set: { self.set(id, $0) })
    }
}

struct ParamControl: View {
    let param: Parameter
    @Binding var value: Float

    var body: some View {
        switch param.kind {
        case .continuous:
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(param.name)
                    Spacer()
                    Text(formatted).monospacedDigit().foregroundStyle(.secondary)
                }
                Slider(value: $value, in: param.range)
            }
        case .toggle:
            Toggle(param.name, isOn: Binding(get: { value >= 0.5 }, set: { value = $0 ? 1 : 0 }))
        case .choice(let options):
            Picker(param.name, selection: $value) {
                ForEach(options, id: \.self) { option in
                    Text(option.label).tag(option.value)
                }
            }
            .pickerStyle(.segmented)
        }
    }

    private var formatted: String {
        let unit = param.unit.rawValue
        let number = param.range.upperBound >= 10_000
            ? Int(value).formatted()
            : String(format: "%.2f", value)
        return number + (unit.isEmpty ? "" : " \(unit)")
    }
}
