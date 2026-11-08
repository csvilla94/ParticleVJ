import AppKit
import SwiftUI

/// Top of the right panel: one click recalls a look; Save stores the current controls and
/// routes. Right-click a preset to update, rename or delete it.
struct PresetPanel: View {
    /// False inside a box that already shows the title.
    var showsTitle = true
    @EnvironmentObject private var presets: PresetStore
    @EnvironmentObject private var randomizer: LookRandomizer
    // Observed so "modified" updates as controls and routes change.
    @EnvironmentObject private var registry: ParameterRegistry
    @EnvironmentObject private var modMatrix: ModMatrix
    @State private var newName = ""
    @State private var renaming: String?
    @State private var renameText = ""
    @State private var confirmDelete: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if showsTitle { Text("Presets").font(.headline) }
                Spacer()
                Button { randomizer.randomize() } label: { Image(systemName: "dice") }
                    .help("Randomize the look (⌘R). Right-click a box's title to randomize just that box.")
                    .accessibilityLabel("Randomize the look")
                Button { randomizer.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                    .help("Undo randomize (⌥⌘R)").disabled(!randomizer.canUndo)
                    .accessibilityLabel("Undo randomize")
                Button { presets.step(-1) } label: { Image(systemName: "chevron.left") }
                    .help("Previous preset (⌘[)").disabled(presets.names.isEmpty)
                    .accessibilityLabel("Previous preset")
                Button { presets.step(1) } label: { Image(systemName: "chevron.right") }
                    .help("Next preset (⌘])").disabled(presets.names.isEmpty)
                    .accessibilityLabel("Next preset")
                Button { presets.refresh(); presets.revealInFinder() } label: { Image(systemName: "folder") }
                    .help("Show the presets folder (copy files there to share presets between Macs)")
                    .accessibilityLabel("Show presets folder")
            }
            .buttonStyle(.borderless)

            if let current = presets.current {
                HStack(spacing: 6) {
                    Text(current).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                    if presets.isModified {
                        Text("modified").font(.caption).foregroundStyle(.orange)
                        Spacer()
                        Button("Update") { presets.save(as: current) }
                            .help("Save the current controls and routes into “\(current)” (⌘S)")
                        Button("Revert") { presets.load(current, morph: false) }
                            .help("Go back to “\(current)” as saved")
                    }
                }
                .font(.callout)
            }

            if presets.names.isEmpty {
                Text("No presets yet. Set up a look, name it below and Save. Presets keep every look, mode and audio setting plus the modulation routes, but not resolution, FPS, alpha or the Syphon name.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    ForEach(presets.names, id: \.self) { name in
                        // Shift-click loads at once, skipping the morph.
                        Button { presets.load(name, morph: !NSEvent.modifierFlags.contains(.shift)) } label: {
                            HStack(spacing: 4) {
                                if name == presets.safe {
                                    Image(systemName: "lifepreserver").foregroundStyle(.green)
                                        .help("Safe preset: ⌘0 (Show → Go to Safe Preset) jumps here")
                                }
                                Text(name).lineLimit(1).truncationMode(.middle)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(name == presets.current ? .accentColor : nil)
                        .accessibilityAddTraits(name == presets.current ? .isSelected : [])
                        .contextMenu {
                            Button("Update with current controls") { presets.save(as: name) }
                            Button("Rename…") { renameText = name; renaming = name }
                            MIDILearnMenu(target: .preset(name))
                            if name == presets.safe {
                                Button("Stop Using as Safe Preset") { presets.setSafe(nil) }
                            } else {
                                Button("Use as Safe Preset (⌘0)") { presets.setSafe(name) }
                            }
                            Divider()
                            Button("Delete…", role: .destructive) { confirmDelete = name }
                        }
                    }
                }
            }

            MorphControls()

            HStack {
                TextField("New preset name", text: $newName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(saveNew)
                Button("Save", action: saveNew)
                    .disabled(PresetStore.cleanName(newName).isEmpty)
            }
            if presets.names.contains(PresetStore.cleanName(newName)) {
                Text("Replaces the preset with this name.").font(.caption).foregroundStyle(.orange)
            }
            if let error = presets.lastError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
        .alert("Rename preset", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Rename") { if let r = renaming { presets.rename(r, to: renameText) }; renaming = nil }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .confirmationDialog("Delete “\(confirmDelete ?? "")”?",
                            isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } })) {
            Button("Delete", role: .destructive) { if let d = confirmDelete { presets.delete(d) }; confirmDelete = nil }
        } message: {
            Text("The preset file goes to the Trash.")
        }
        .onAppear { presets.refresh() }
    }

    private func saveNew() {
        let name = PresetStore.cleanName(newName)
        guard !name.isEmpty else { return }
        presets.save(as: name)
        newName = ""
    }
}

/// How presets change (M4.1): at once, over Morph time, or over a number of beats.
private struct MorphControls: View {
    @EnvironmentObject private var registry: ParameterRegistry
    private var synced: Bool { registry.value(.morphSync) >= 0.5 }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Morph").font(.subheadline.weight(.semibold))
                Spacer()
                Toggle("Sync to beat", isOn: Binding(get: { synced }, set: { registry.set(.morphSync, $0 ? 1 : 0) }))
                    .toggleStyle(.checkbox)
                    .help("Glide over a number of beats at the detected tempo (falls back to Morph time without one)")
            }
            if synced {
                ParamControl(param: ParameterRegistry.definition(.morphDivision), value: registry.binding(for: .morphDivision))
            } else {
                ParamControl(param: ParameterRegistry.definition(.morphTime), value: registry.binding(for: .morphTime))
            }
            Text(synced || registry.value(.morphTime) > 0
                 ? "Presets glide into each other. Menus, switches and Count change halfway. Shift-click a preset to jump straight to it."
                 : "Presets switch at once. Raise Morph time to glide between them.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
