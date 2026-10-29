import AppKit

/// Mouse navigation on the preview, the way TouchDesigner's viewer does it (reference 2):
/// left-drag tumbles (Angle / Tilt), right-drag pans (the image follows the cursor),
/// middle-drag left/right and the scroll wheel zoom (Distance), H homes to the flat front view.
/// Trackpad: Shift-drag pans, Option-drag dollies, pinch dollies.
/// Everything goes through the parameter registry, so audio modulation and the orbit LFO
/// still add on top, presets save the result, and the sliders follow.
@MainActor
final class CameraNavigator {
    enum Mode { case tumble, pan, dolly }

    /// Degrees of Angle / Tilt per point dragged.
    static let tumbleDegreesPerPoint: Float = 0.3
    /// Distance is multiplied by e^(−points × this) when dollying in.
    static let dollyPerPoint: Float = 0.005
    static let dollyPerScrollPoint: Float = 0.004

    private let registry: ParameterRegistry
    /// The output's size in pixels (its aspect decides how it's letterboxed in the preview).
    private let outputSize: () -> CGSize

    init(registry: ParameterRegistry, outputSize: @escaping () -> CGSize) {
        self.registry = registry
        self.outputSize = outputSize
    }

    static func mode(button: Int, modifiers: NSEvent.ModifierFlags) -> Mode {
        switch button {
        case 2: return .dolly                    // middle
        case 1: return .pan                      // right (and Control-click)
        default:
            if modifiers.contains(.shift) { return .pan }
            if modifiers.contains(.option) { return .dolly }
            return .tumble
        }
    }

    /// `dx`, `dy` in points, y up. `viewSize` is the preview view's size in points.
    func drag(_ mode: Mode, dx: CGFloat, dy: CGFloat, viewSize: CGSize) {
        switch mode {
        case .tumble:
            // Drag right: the cloud turns to follow (its right side recedes). Drag down: its
            // top comes toward you.
            add(.cameraYaw, Float(dx) * Self.tumbleDegreesPerPoint)
            add(.cameraPitch, -Float(dy) * Self.tumbleDegreesPerPoint)
        case .pan:
            // The visible height at the pivot is Distance frame-heights, shown over the
            // letterboxed output's height in points, so the image tracks the cursor exactly.
            let shown = Self.displayedHeight(view: viewSize, output: outputSize())
            guard shown > 0 else { return }
            let unitsPerPoint = registry.value(.cameraDistance) / Float(shown)
            add(.cameraPanX, Float(dx) * unitsPerPoint)
            add(.cameraPanY, Float(dy) * unitsPerPoint)
        case .dolly:
            // Dragging right (or up) zooms in.
            dolly(by: Float(dx + dy) * Self.dollyPerPoint)
        }
    }

    /// Scroll up / away from you moves in.
    func scroll(dy: CGFloat, precise: Bool) {
        dolly(by: Float(dy) * (precise ? Self.dollyPerScrollPoint : Self.dollyPerScrollPoint * 10))
    }

    func magnify(_ amount: CGFloat) { dolly(by: Float(amount)) }

    /// TouchDesigner's H: straight-on, framed, centered.
    func home() {
        registry.set([.cameraYaw: 0, .cameraPitch: 0, .cameraDistance: 1, .cameraPanX: 0, .cameraPanY: 0])
    }

    private func dolly(by amount: Float) {
        registry.set(.cameraDistance, registry.value(.cameraDistance) * exp(-amount))
    }

    private func add(_ id: ParamID, _ delta: Float) {
        registry.set(id, registry.value(id) + delta)
    }

    /// Height in points of the output as drawn in the preview (aspect-fit).
    static func displayedHeight(view: CGSize, output: CGSize) -> CGFloat {
        guard view.width > 0, view.height > 0, output.width > 0, output.height > 0 else { return view.height }
        return min(view.height, view.width * output.height / output.width)
    }
}
