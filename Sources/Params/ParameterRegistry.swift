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
        values = next
        publish()
    }

    func reset(_ id: ParamID) { set(id, Self.definition(id).defaultValue) }

    func resetAll() {
        values = Self.definitions.map(\.defaultValue)
        publish()
    }

    func snapshot() -> ParamSnapshot { ParamSnapshot(values: values, version: version, morph: morph) }

    private func publish() {
        version &+= 1
        snapshotBox.set(ParamSnapshot(values: values, version: version, morph: morph))
    }
}
