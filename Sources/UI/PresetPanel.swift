import SwiftUI

/// Top of the right panel: one click recalls a look; Save stores the current controls and
/// routes. Right-click a preset to update, rename or delete it.
struct PresetPanel: View {
    /// False inside a box that already shows the title.
    var showsTitle = true
    @EnvironmentObject private var presets: PresetStore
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
                        Button("Revert") { presets.load(current) }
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
                        Button { presets.load(name) } label: {
                            Text(name).lineLimit(1).truncationMode(.middle)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(name == presets.current ? .accentColor : nil)
                        .accessibilityAddTraits(name == presets.current ? .isSelected : [])
                        .contextMenu {
                            Button("Update with current controls") { presets.save(as: name) }
                            Button("Rename…") { renameText = name; renaming = name }
                            Divider()
                            Button("Delete…", role: .destructive) { confirmDelete = name }
                        }
                    }
                }
            }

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
