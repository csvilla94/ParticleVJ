import Combine
import Foundation

/// Single source of truth for parameter values. UI controls bind here; the render
/// thread only ever sees `ParamSnapshot`s published through a non-blocking box.
@MainActor
final class ParameterRegistry: ObservableObject {
    nonisolated static let definitions = Parameter.definitions
    nonisolated private static let indices: [ParamID: Int] = Dictionary(
        uniqueKeysWithValues: definitions.enumerated().map { ($1.id, $0) })

    nonisolated static func index(of id: ParamID) -> Int {
        guard let i = indices[id] else { fatalError("Unregistered parameter \(id.rawValue)") }
        return i
    }

    nonisolated static func definition(_ id: ParamID) -> Parameter { definitions[index(of: id)] }

    @Published private(set) var values: [Float]
    private var version: UInt64 = 0
    /// The latest morph request, carried by every published snapshot (see ParamSnapshot.morph).
    private var morph: MorphSpec?

    /// Read by the render thread with `tryGet()`.
    nonisolated let snapshotBox: TryLockBox<ParamSnapshot>

    /// Undo / redo (owner request, 2026-11-12: ⌘Z, ⇧⌘Z / ⌘Y). The main window's undo manager,
    /// set when it appears. Every change is undoable; changes closer together than
    /// `undoGroupGap` (a slider drag, a knob turn, a preset load) undo as one step.
    weak var undoManager: UndoManager?
    static let undoGroupGap: TimeInterval = 0.6
    private var lastChange = Date.distantPast
    /// The clock, replaceable in tests.
    var now: () -> Date = Date.init

    init() {
        let defaults = Self.definitions.map(\.defaultValue)
        values = defaults
        snapshotBox = TryLockBox(ParamSnapshot(values: defaults, version: 0))
    }

    func value(_ id: ParamID) -> Float { values[Self.index(of: id)] }

    func set(_ id: ParamID, _ newValue: Float) {
        let i = Self.index(of: id)
        let v = Self.definitions[i].sanitize(newValue)
        guard values[i] != v else { return }
        recordUndo(before: values)
        values[i] = v
        publish()
    }

    /// Sets several at once (a preset) and publishes a single snapshot, so the render thread
    /// never sees half of a change. With a duration, the render thread glides to them (M4.1).
    func set(_ newValues: [ParamID: Float], morphSeconds: Float = 0, morphBeats: Float = 0) {
        if morphSeconds > 0 || morphBeats > 0 {
            morph = MorphSpec(id: (morph?.id ?? 0) &+ 1, seconds: morphSeconds, beats: morphBeats)
        }
        var next = values
        for (id, v) in newValues {
            let i = Self.index(of: id)
            next[i] = Self.definitions[i].sanitize(v)
        }
        guard next != values else { return }
        recordUndo(before: values)
        values = next
        publish()
    }

    func reset(_ id: ParamID) { set(id, Self.definition(id).defaultValue) }

    func resetAll() {
        let defaults = Self.definitions.map(\.defaultValue)
        guard defaults != values else { return }
        recordUndo(before: values)
        values = defaults
        publish()
    }

    /// The first change after a pause saves what the controls were; the rest of the gesture
    /// joins that step.
    private func recordUndo(before: [Float]) {
        let time = now()
        defer { lastChange = time }
        guard let undoManager, time.timeIntervalSince(lastChange) > Self.undoGroupGap else { return }
        registerRestore(before, on: undoManager)
    }

    private func registerRestore(_ saved: [Float], on undoManager: UndoManager) {
        // A window's undo manager groups by event; one that doesn't (tests) gets a group per step.
        let ownGroup = !undoManager.groupsByEvent
        if ownGroup { undoManager.beginUndoGrouping() }
        undoManager.registerUndo(withTarget: self) { registry in registry.restore(saved) }
        undoManager.setActionName("Control Changes")
        if ownGroup { undoManager.endUndoGrouping() }
    }

    /// Undo or redo: puts the saved values back and registers the way back (the undo
    /// manager files it as redo during an undo, and as undo during a redo).
    private func restore(_ saved: [Float]) {
        if let undoManager { registerRestore(values, on: undoManager) }
        values = saved
        publish()
        lastChange = .distantPast   // the next change starts a new step
    }

    func snapshot() -> ParamSnapshot { ParamSnapshot(values: values, version: version, morph: morph) }

    private func publish() {
        version &+= 1
        snapshotBox.set(ParamSnapshot(values: values, version: version, morph: morph))
    }
}
