import SwiftUI

/// "MIDI Learn" (and "Remove MIDI mapping") for a context menu: a control, a preset.
struct MIDILearnMenu: View {
    let target: MIDITarget
    @EnvironmentObject private var midi: MIDIController

    var body: some View {
        Divider()
        Button("MIDI Learn") { midi.startLearning(target) }
        let existing = midi.mappings(for: target)
        if !existing.isEmpty {
            Button("Remove MIDI Mapping (\(existing.map(\.control.label).joined(separator: ", ")))") {
                existing.forEach { midi.remove($0.id) }
            }
        }
    }
}

/// Left panel (M4.3): MIDI devices, learn mode, actions to map, and every mapping.
struct MIDIPanel: View {
    @EnvironmentObject private var midi: MIDIController

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if !midi.available {
                    Text("MIDI isn't available on this Mac right now.").foregroundStyle(.orange)
                } else if midi.sources.isEmpty {
                    Text("No MIDI devices. Plug in a controller (or enable the IAC bus); it's picked up automatically.")
                        .foregroundStyle(.secondary)
                } else {
                    Text("Listening to: " + midi.sources.joined(separator: ", ")).foregroundStyle(.secondary)
                }
            }
            .font(.caption)
            .fixedSize(horizontal: false, vertical: true)

            if let target = midi.learning {
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: "dot.radiowaves.left.and.right").foregroundStyle(Color.accentColor)
                    Text("Move a knob, fader or pad for \(target.label)…")
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Cancel") { midi.cancelLearning() }
                }
                .font(.callout)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(0.12)))
            }

            HStack {
                Text(midi.mappings.isEmpty ? "No mappings yet." : "\(midi.mappings.count) mapped")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Menu {
                    ForEach([MIDITarget.randomize, .undoRandomize, .nextPreset, .previousPreset, .safePreset], id: \.self) { target in
                        Button(target.label) { midi.startLearning(target) }
                    }
                } label: {
                    Label("Learn action", systemImage: "plus")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Map a button to Randomize, Undo randomize or stepping through presets")
            }
            Text("Right-click any control on the right, or a preset, and choose MIDI Learn. Knobs and faders sweep a control's range; pads flip switches and recall presets.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(midi.mappings) { mapping in
                HStack(spacing: 6) {
                    Text(mapping.control.label)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(midi.lastControl == mapping.control ? Color.accentColor : .secondary)
                        .frame(width: 92, alignment: .leading)
                    Text(mapping.target.label).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button { midi.remove(mapping.id) } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove \(mapping.control.label)")
                }
                .font(.callout)
            }
            if midi.mappings.count > 1 {
                Button("Remove all MIDI mappings", role: .destructive) { midi.removeAll() }.font(.caption)
            }
        }
    }
}
