/// An immutable copy of every parameter value, read once per frame by the render thread.
struct ParamSnapshot: Sendable {
    private let values: [Float]
    let version: UInt64
    /// The latest preset morph request (M4.1). Every snapshot carries it, so a slider moved
    /// right after a preset load can't hide it from the render thread; a new `id` starts a morph.
    let morph: MorphSpec?

    init(values: [Float], version: UInt64, morph: MorphSpec? = nil) {
        self.values = values
        self.version = version
        self.morph = morph
    }

    subscript(id: ParamID) -> Float { values[ParameterRegistry.index(of: id)] }

    func bool(_ id: ParamID) -> Bool { self[id] >= 0.5 }

    /// Each value plus `offsets[index]` (same order as the registry), clamped to its range.
    /// Used for audio modulation; only modulatable (continuous) parameters get offsets.
    func adding(_ offsets: [Float]) -> ParamSnapshot {
        var next = values
        for i in offsets.indices where offsets[i] != 0 {
            next[i] = ParameterRegistry.definitions[i].sanitize(values[i] + offsets[i])
        }
        return ParamSnapshot(values: next, version: version, morph: morph)
    }

    /// Every value from `transform(index, value)`, keeping version and morph.
    func mapping(_ transform: (Int, Float) -> Float) -> ParamSnapshot {
        ParamSnapshot(values: values.enumerated().map { transform($0.offset, $0.element) }, version: version, morph: morph)
    }

    func value(at index: Int) -> Float { values[index] }
}

extension ParamSnapshot {
    /// Every parameter at its default, with some overridden (sanitized). For headless runs
    /// such as the benchmark, which don't go through the registry UI.
    static func defaults(overriding overrides: [ParamID: Float] = [:]) -> ParamSnapshot {
        var values = ParameterRegistry.definitions.map(\.defaultValue)
        for (id, value) in overrides {
            values[ParameterRegistry.index(of: id)] = ParameterRegistry.definition(id).sanitize(value)
        }
        return ParamSnapshot(values: values, version: 0)
    }
}
