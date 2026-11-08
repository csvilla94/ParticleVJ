import Combine
import Foundation

/// A knob, fader or pad on a MIDI device: CC or note, on a channel.
struct MIDIControl: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case cc, note }
    var kind: Kind
    var channel: UInt8
    var number: UInt8

    init(kind: Kind, channel: UInt8, number: UInt8) {
        self.kind = kind
        self.channel = channel
        self.number = number
    }

    init(_ message: MIDIMessage) {
        self.init(kind: message.kind == .cc ? .cc : .note, channel: message.channel, number: message.number)
    }

    /// "CC 21 · ch 1", "Note C3 · ch 10".
    var label: String {
        let what = kind == .cc ? "CC \(number)" : "Note \(Self.noteName(number))"
        return "\(what) · ch \(channel + 1)"
    }

    static func noteName(_ n: UInt8) -> String {
        let names = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
        return "\(names[Int(n) % 12])\(Int(n) / 12 - 2)"   // middle C (60) = C3, as in Ableton
    }
}

/// What a MIDI control does.
enum MIDITarget: Codable, Hashable, Sendable {
    case parameter(ParamID)
    case preset(String)
    case nextPreset
    case previousPreset
    case randomize
    case undoRandomize
    case safePreset

    var label: String {
        switch self {
        case .parameter(let id): return ParameterRegistry.definition(id).name + " (\(ParamPanel.groupTitle(id)))"
        case .preset(let name): return "Preset “\(name)”"
        case .nextPreset: return "Next preset"
        case .previousPreset: return "Previous preset"
        case .randomize: return "Randomize look"
        case .undoRandomize: return "Undo randomize"
        case .safePreset: return "Panic: safe preset"
        }
    }

    /// Actions fire once per press; parameters follow the control.
    var isAction: Bool { if case .parameter = self { return false } else { return true } }
}

struct MIDIMapping: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var control: MIDIControl
    var target: MIDITarget
}

/// Applies a control's value to a parameter.
enum MIDIValue {
    /// The parameter value for a CC (0…127) or note velocity: spread over the range (log-spaced
    /// for log-scale parameters), one step per menu choice, on above the middle for switches.
    static func parameterValue(_ midi: UInt8, for p: Parameter) -> Float {
        let t = Float(midi) / 127
        switch p.kind {
        case .toggle:
            return midi >= 64 ? 1 : 0
        case .choice(let choices):
            guard !choices.isEmpty else { return p.defaultValue }
            return choices[min(Int(t * Float(choices.count)), choices.count - 1)].value
        case .continuous, .integer:
            let r = p.range
            if p.logScale, r.lowerBound > 0 { return p.sanitize(exp(log(r.lowerBound) + (log(r.upperBound) - log(r.lowerBound)) * t)) }
            return p.sanitize(r.lowerBound + (r.upperBound - r.lowerBound) * t)
        }
    }
}

/// MIDI mappings, learn mode and applying incoming messages (main thread). Mappings are rig
/// settings: saved on this Mac, not in presets.
@MainActor
final class MIDIController: ObservableObject {
    static let defaultsKey = "midi.mappings"

    @Published private(set) var mappings: [MIDIMapping] = []
    /// Waiting for a control to assign to this target (nil: not learning).
    @Published private(set) var learning: MIDITarget?
    @Published private(set) var sources: [String] = []
    @Published private(set) var available = false
    /// The last control seen and when (for the activity light).
    @Published private(set) var lastControl: MIDIControl?

    private let registry: ParameterRegistry
    private let presets: PresetStore
    private let randomizer: LookRandomizer
    private let defaults: UserDefaults
    /// Beat clock from any MIDI source (Tempo → Mode → MIDI clock).
    let clock: MIDIClock
    private var input: MIDIInput?
    /// Messages from the MIDI thread, applied together once per main-loop turn (a fast knob
    /// sends hundreds a second; the UI only needs the latest per control).
    private let pending = TryLockBox<(messages: [MIDIMessage], flushScheduled: Bool)>(([], false))

    init(registry: ParameterRegistry, presets: PresetStore, randomizer: LookRandomizer,
         clock: MIDIClock = MIDIClock(), defaults: UserDefaults = .standard) {
        self.clock = clock
        self.registry = registry
        self.presets = presets
        self.randomizer = randomizer
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.defaultsKey),
           let saved = try? JSONDecoder().decode([MIDIMapping].self, from: data) {
            mappings = saved.filter {
                if case .parameter(let id) = $0.target { return ParamID.allCases.contains(id) }
                return true
            }
        }
    }

    /// Starts listening to MIDI (call once at launch).
    func start() {
        let pending = pending
        let input = MIDIInput(clock: clock, onMessage: { [weak self] message in
            // MIDI thread: queue it, and schedule one flush unless one is already waiting.
            let schedule = pending.update { state -> Bool in
                state.messages.append(message)
                defer { state.flushScheduled = true }
                return !state.flushScheduled
            }
            if schedule { DispatchQueue.main.async { self?.flush() } }
        }, onSourcesChanged: { [weak self] names in
            DispatchQueue.main.async { self?.sources = names }
        })
        available = input.start()
        self.input = input
    }

    private func flush() {
        let messages = pending.update { state -> [MIDIMessage] in
            defer { state = ([], false) }
            return state.messages
        }
        handle(messages)
    }

    /// Applies messages in order (internal for tests). Parameter changes are collected and
    /// published as one update.
    func handle(_ messages: [MIDIMessage]) {
        var values: [ParamID: Float] = [:]
        for message in messages {
            let control = MIDIControl(message)
            if lastControl != control { lastControl = control }
            if let target = learning {
                // Learn on a CC move or a pad press (not its release).
                guard message.kind != .noteOff else { continue }
                learn(control, for: target)
                continue
            }
            for mapping in mappings where mapping.control == control {
                switch mapping.target {
                case .parameter(let id):
                    let p = ParameterRegistry.definition(id)
                    if message.kind == .cc {
                        values[id] = MIDIValue.parameterValue(message.value, for: p)
                    } else if message.kind == .noteOn {
                        // A pad flips a switch or menu-free value between its ends; velocity sets
                        // continuous values.
                        if case .toggle = p.kind {
                            values[id] = (values[id] ?? registry.value(id)) >= 0.5 ? 0 : 1
                        } else {
                            values[id] = MIDIValue.parameterValue(message.value, for: p)
                        }
                    }
                default:
                    // Actions fire on a pad press or a CC pushed past the middle.
                    let pressed = message.kind == .noteOn || (message.kind == .cc && message.value >= 64)
                    if pressed { perform(mapping.target) }
                }
            }
        }
        if !values.isEmpty { registry.set(values) }
    }

    private func perform(_ target: MIDITarget) {
        switch target {
        case .parameter: break
        case .preset(let name): presets.load(name)
        case .nextPreset: presets.step(1)
        case .previousPreset: presets.step(-1)
        case .randomize: randomizer.randomize()
        case .undoRandomize: randomizer.undo()
        case .safePreset: presets.goSafe()
        }
    }

    // MARK: Learn and edit

    /// The next control moved is assigned to `target` (replacing other mappings of that control).
    func startLearning(_ target: MIDITarget) { learning = target }
    func cancelLearning() { learning = nil }

    private func learn(_ control: MIDIControl, for target: MIDITarget) {
        mappings.removeAll { $0.control == control }
        mappings.append(MIDIMapping(control: control, target: target))
        learning = nil
        save()
    }

    func remove(_ id: UUID) {
        mappings.removeAll { $0.id == id }
        save()
    }

    func removeAll() {
        mappings.removeAll()
        save()
    }

    func mappings(for target: MIDITarget) -> [MIDIMapping] { mappings.filter { $0.target == target } }

    private func save() {
        if let data = try? JSONEncoder().encode(mappings) { defaults.set(data, forKey: Self.defaultsKey) }
    }
}
