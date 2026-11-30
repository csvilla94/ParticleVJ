import AppKit
import Combine
import Foundation

/// A saved look: parameter values plus modulation routes. Stored as one JSON file per preset,
/// so presets can be copied between machines. Values are keyed by parameter id, so presets
/// saved before a parameter existed load with that parameter at its default.
struct Preset: Codable, Equatable {
    static let formatVersion = 1

    var formatVersion = Preset.formatVersion
    var name: String
    var savedAt = Date()
    var parameters: [String: Float]
    var routes: [ModRoute]

    /// Rig settings, not part of a look: recalling a preset never changes what Resolume
    /// receives (size, rate, alpha), the test signal, or the tempo settings.
    static func isIncluded(_ id: ParamID) -> Bool {
        switch id {
        case .outputTargetFPS, .outputResolution, .outputCustomWidth, .outputCustomHeight, .outputAlpha:
            return false
        // A show control like Freeze: a preset saved mid-blackout must not load black.
        case .flickerBlackout:
            return false
        default:
            // Tempo (Detect / Manual / MIDI clock, BPM, range) is how the rig follows the music,
            // not a look: loading a preset keeps it (owner request, 2026-11-30).
            return !["test", "morph", "governor", "show", "tempo"].contains(id.group)
        }
    }

    static var includedIDs: [ParamID] { ParamID.allCases.filter(isIncluded) }

    /// Every included parameter: the saved value, or its default if the preset predates it.
    var resolvedValues: [ParamID: Float] {
        Dictionary(uniqueKeysWithValues: Self.includedIDs.map { id in
            (id, parameters[id.rawValue] ?? ParameterRegistry.definition(id).defaultValue)
        })
    }
}

/// The presets folder and the one currently loaded.
@MainActor
final class PresetStore: ObservableObject {
    @Published private(set) var names: [String] = []
    /// The last preset saved or loaded (nil: none yet, or it was deleted).
    @Published private(set) var current: String?
    @Published private(set) var lastError: String?
    /// The preset the panic key jumps to (owner's choice; remembered between launches).
    @Published private(set) var safe: String?

    let directory: URL
    private let registry: ParameterRegistry
    private let modMatrix: ModMatrix
    /// What `current` held when it was loaded or saved, to tell whether the controls changed since.
    private var currentPreset: Preset?
    private let defaults: UserDefaults
    /// The detected tempo (BPM, 0 = none), for beat-synced morphs. Set by AppState.
    var tempoBPM: () -> Double = { 0 }
    /// Counts loads, so a delayed route switch from an older morph is skipped.
    private var loadCount = 0
    /// Watches the presets folder, so files added or removed outside the app (Finder, a copy
    /// from the other laptop, presets made by Claude) show up at once (owner, 2026-11-19:
    /// "can't find the presets").
    private var folderWatch: DispatchSourceFileSystemObject?

    nonisolated static let defaultDirectory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("ParticleVJ/Presets", isDirectory: true)
    static let currentKey = "presets.current"
    static let safeKey = "presets.safe"

    init(registry: ParameterRegistry, modMatrix: ModMatrix, directory: URL = PresetStore.defaultDirectory,
         defaults: UserDefaults = .standard) {
        self.registry = registry
        self.modMatrix = modMatrix
        self.directory = directory
        self.defaults = defaults
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        refresh()
        // The controls themselves aren't saved between launches; remember which preset was
        // last used so it can be re-loaded with one click (it isn't applied automatically).
        if let name = defaults.string(forKey: Self.currentKey), names.contains(name) {
            current = name
            currentPreset = try? read(name)
        }
        if let name = defaults.string(forKey: Self.safeKey), names.contains(name) { safe = name }
        watchFolder()
    }

    private func watchFolder() {
        let fd = open(directory.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete],
                                                               queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.refresh() } }
        source.setCancelHandler { close(fd) }
        source.resume()
        folderWatch = source
    }

    /// Makes `name` the safe preset (nil clears it).
    func setSafe(_ name: String?) {
        safe = name
        defaults.set(name, forKey: Self.safeKey)
    }

    /// Panic key: lights back on, unfrozen, and the safe preset at once (no morph). With no
    /// safe preset it only clears Blackout and Freeze.
    func goSafe() {
        registry.set([.showFreeze: 0, .flickerBlackout: 0])
        if let safe, names.contains(safe) { load(safe, morph: false) }
    }

    /// Re-reads the folder (presets may be copied in from another machine).
    func refresh() {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        names = files.filter { $0.pathExtension == "json" }
            .map { $0.deletingPathExtension().lastPathComponent }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        if let current, !names.contains(current) { setCurrent(nil, preset: nil) }
    }

    /// True when the controls or routes differ from the current preset as loaded or saved.
    var isModified: Bool {
        guard let currentPreset else { return false }
        return capture(name: currentPreset.name).resolvedValues != currentPreset.resolvedValues
            || modMatrix.routes != currentPreset.routes
    }

    func capture(name: String) -> Preset {
        Preset(name: name,
               parameters: Dictionary(uniqueKeysWithValues: Preset.includedIDs.map { ($0.rawValue, registry.value($0)) }),
               routes: modMatrix.routes)
    }

    /// Saves the current controls and routes under `name`, replacing a preset of that name.
    func save(as rawName: String) {
        let name = Self.cleanName(rawName)
        guard !name.isEmpty else { return }
        let preset = capture(name: name)
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(preset).write(to: url(name), options: .atomic)
            lastError = nil
            refresh()
            setCurrent(name, preset: preset)
        } catch {
            lastError = "Couldn't save “\(name)”: \(error.localizedDescription)"
        }
    }

    /// Applies a preset: all included parameters in one update, then its routes. With a Morph
    /// time (and `morph` true), the render thread glides there and the routes switch halfway.
    func load(_ name: String, morph: Bool = true) {
        do {
            let preset = try read(name)
            let routes = preset.routes.filter {
                ParamID.allCases.contains($0.target) && ParameterRegistry.definition($0.target).modulatable
            }
            let seconds = morph ? registry.value(.morphTime) : 0
            let beats = morph && registry.value(.morphSync) >= 0.5 ? registry.value(.morphDivision) : 0
            let duration = MorphSpec(id: 0, seconds: seconds, beats: beats).duration(bpm: tempoBPM())
            if morph { registry.glide(to: preset.resolvedValues) } else { registry.set(preset.resolvedValues) }
            loadCount += 1
            if duration > 0.01 {
                let load = loadCount
                DispatchQueue.main.asyncAfter(deadline: .now() + duration / 2) { [weak self] in
                    guard let self, self.loadCount == load else { return }
                    self.modMatrix.replace(with: routes)
                }
            } else {
                modMatrix.replace(with: routes)
            }
            lastError = nil
            setCurrent(name, preset: capture(name: name))
        } catch {
            lastError = "Couldn't load “\(name)”: \(error.localizedDescription)"
            refresh()
        }
    }

    /// Moves the preset file to the Trash (recoverable from there).
    func delete(_ name: String) {
        do {
            try FileManager.default.trashItem(at: url(name), resultingItemURL: nil)
            lastError = nil
            if safe == name { setSafe(nil) }
        } catch {
            lastError = "Couldn't delete “\(name)”: \(error.localizedDescription)"
        }
        refresh()
    }

    func rename(_ name: String, to rawNewName: String) {
        let newName = Self.cleanName(rawNewName)
        guard !newName.isEmpty, newName != name, var preset = try? read(name) else { return }
        preset.name = newName
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(preset).write(to: url(newName), options: .atomic)
            try FileManager.default.removeItem(at: url(name))
            let wasCurrent = current == name
            refresh()
            if safe == name { setSafe(newName) }
            if wasCurrent { setCurrent(newName, preset: currentPreset.map { var p = $0; p.name = newName; return p }) }
        } catch {
            lastError = "Couldn't rename “\(name)”: \(error.localizedDescription)"
        }
    }

    /// Loads the next or previous preset in the list (wraps around).
    func step(_ offset: Int) {
        guard !names.isEmpty else { return }
        let i = current.flatMap { names.firstIndex(of: $0) } ?? (offset > 0 ? -1 : 0)
        load(names[((i + offset) % names.count + names.count) % names.count])
    }

    func revealInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([current.map(url) ?? directory])
    }

    private func setCurrent(_ name: String?, preset: Preset?) {
        current = name
        currentPreset = preset
        defaults.set(name, forKey: Self.currentKey)
    }

    private func read(_ name: String) throws -> Preset {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Preset.self, from: Data(contentsOf: url(name)))
    }

    private func url(_ name: String) -> URL { directory.appendingPathComponent(name + ".json") }

    /// File-safe: no slashes or colons, no leading dot, trimmed.
    static func cleanName(_ raw: String) -> String {
        var name = raw.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix(".") { name.removeFirst() }
        return String(name.prefix(80))
    }
}
