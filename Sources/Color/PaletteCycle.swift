import Foundation

/// Palette cycle (owner request, 2026-10-31: "transition through different color profiles
/// every 10 minutes", including the clip's own colors). Holds each step for the interval,
/// then crossfades to the next: Clip colors → every palette in order → Clip colors…
/// Starts from the chosen Palette, and starts over whenever that choice changes. Render thread.
struct PaletteCycle: Equatable {
    /// Palette values (0 = clip colors) being shown and faded to, and how far (0…1, eased).
    private(set) var current = 0
    private(set) var next = 0
    private(set) var blend: Float = 0
    /// Seconds until the next crossfade starts (0 while fading or off).
    private(set) var secondsToNext: Double = 0
    private var chosen = -1
    private var held: Double = 0
    private var fading: Double?

    mutating func advance(dt: Double, enabled: Bool, chosen newChosen: Int, steps: Int,
                          minutes: Float, fadeSeconds: Float) {
        let interval = Double(max(minutes, 0.01)) * 60
        if !enabled || newChosen != chosen {
            chosen = newChosen
            current = newChosen
            next = newChosen
            blend = 0
            held = 0
            fading = nil
        }
        guard enabled, steps > 1 else { secondsToNext = 0; return }

        if let elapsed = fading {
            let t = elapsed + dt
            if t >= Double(fadeSeconds) {
                current = next
                blend = 0
                fading = nil
                held = 0
            } else {
                fading = t
                let x = Float(t / Double(max(fadeSeconds, 0.001)))
                blend = x * x * (3 - 2 * x)
            }
        } else {
            held += dt
            if held >= interval {
                next = (current + 1) % steps
                if fadeSeconds <= 0 {
                    current = next
                    held = 0
                } else {
                    fading = 0
                }
            }
        }
        secondsToNext = fading == nil ? max(interval - held, 0) : 0
    }

    /// Applies the cycle to the settings the frame is drawn with.
    func apply(to settings: inout ParticleSettings) {
        settings.palette = current
        settings.paletteNext = next
        settings.paletteBlend = blend
    }
}
