/// An immutable copy of every parameter value, read once per frame by the render thread.
struct ParamSnapshot: Sendable {
    private let values: [Float]
    let version: UInt64

    init(values: [Float], version: UInt64) {
        self.values = values
        self.version = version
    }

    subscript(id: ParamID) -> Float { values[ParameterRegistry.index(of: id)] }

    func bool(_ id: ParamID) -> Bool { self[id] >= 0.5 }
}
