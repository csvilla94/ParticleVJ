import Foundation

/// MIDI beat clock in (owner request, 2026-11-08: the CDJs' tempo, e.g. relayed by Beat Link
/// Trigger, or any app or device that sends clock). 24 ticks per beat; Start puts the next
/// tick on beat 0. CoreMIDI's thread writes, the render thread reads without waiting.
final class MIDIClock: @unchecked Sendable {
    enum Event: Sendable { case tick, start, stop, `continue` }

    /// What the render thread needs to place the beat between ticks.
    struct Reading: Equatable, Sendable {
        /// Tempo from the recent tick spacing (0 until enough ticks have arrived).
        var bpm: Double = 0
        /// Beats since Start at the last tick (or since the first tick seen).
        var beats: Double = 0
        /// FrameClock time of the last tick (0 = none yet).
        var lastTick: UInt64 = 0
        /// Stopped after a Stop message, running again after Start / Continue.
        var running = true
    }

    static let ticksPerBeat = 24
    /// Tick spacing is averaged over this many ticks (two beats): steady with a network
    /// clock's jitter, and follows a tempo change within a couple of beats.
    static let window = 48
    /// A gap this long (seconds) means the clock went away; the spacing starts over.
    static let gapSeconds = 0.5

    private struct Core {
        var times = [UInt64](repeating: 0, count: MIDIClock.window)
        var stored = 0
        var next = 0
        var ticks = -1
        var reading = Reading()
    }

    private let core = TryLockBox(Core())

    /// MIDI thread: one clock message at FrameClock time `time`.
    func receive(_ event: Event, at time: UInt64) {
        core.mutate { c in
            switch event {
            case .start:
                c.ticks = -1
                c.reading.running = true
            case .stop:
                c.reading.running = false
            case .continue:
                c.reading.running = true
            case .tick:
                if c.stored > 0, FrameClock.seconds(ticks: time &- c.reading.lastTick) > Self.gapSeconds {
                    c.stored = 0
                }
                c.times[c.next] = time
                c.next = (c.next + 1) % Self.window
                c.stored = min(c.stored + 1, Self.window)
                c.ticks += 1
                c.reading.lastTick = time
                c.reading.beats = Double(c.ticks) / Double(Self.ticksPerBeat)
                if c.stored >= 12 {
                    let oldest = c.times[(c.next - c.stored + Self.window) % Self.window]
                    let spacing = FrameClock.seconds(ticks: time &- oldest) / Double(c.stored - 1)
                    if spacing > 0 { c.reading.bpm = 60 / (spacing * Double(Self.ticksPerBeat)) }
                }
            }
        }
    }

    /// Render thread: the latest reading, or nil if the MIDI thread holds the lock right now.
    func reading() -> Reading? { core.tryGet()?.reading }
}
