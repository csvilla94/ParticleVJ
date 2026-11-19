import AppKit
import Metal
import QuartzCore
import SwiftUI

/// Hosts the CAMetalLayer the render thread presents into. The view only reports
/// its layer and visibility; it never drives rendering.
struct PreviewView: NSViewRepresentable {
    let target: TryLockBox<PreviewTarget>
    var navigator: CameraNavigator?

    func makeNSView(context: Context) -> PreviewNSView {
        let view = PreviewNSView(target: target)
        view.navigator = navigator
        return view
    }

    func updateNSView(_ nsView: PreviewNSView, context: Context) {
        nsView.navigator = navigator
    }

    static func dismantleNSView(_ nsView: PreviewNSView, coordinator: ()) {
        nsView.detach()
    }
}

final class PreviewNSView: NSView {
    private let target: TryLockBox<PreviewTarget>
    private let metalLayer = CAMetalLayer()
    private var observers: [NSObjectProtocol] = []
    /// TouchDesigner-style camera navigation (see CameraNavigator).
    var navigator: CameraNavigator?
    private var dragMode: CameraNavigator.Mode?
    private var lastDragPoint: CGPoint?

    /// `vsync`: the fullscreen output waits for the screen's refresh (no tearing on a
    /// projector or TV); the preview never does, so it can't hold anything up.
    init(target: TryLockBox<PreviewTarget>, vsync: Bool = false) {
        self.target = target
        super.init(frame: .zero)
        metalLayer.device = MTLCreateSystemDefaultDevice()
        metalLayer.pixelFormat = Renderer.outputPixelFormat
        metalLayer.framebufferOnly = true
        metalLayer.maximumDrawableCount = 3
        // Don't let presentation pace or block the render thread.
        metalLayer.displaySyncEnabled = vsync
        metalLayer.allowsNextDrawableTimeout = true
        metalLayer.isOpaque = true
        wantsLayer = true
        layer = metalLayer
        layerContentsRedrawPolicy = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func makeBackingLayer() -> CALayer { metalLayer }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        guard let window else {
            publish()
            return
        }
        let names: [Notification.Name] = [
            NSWindow.didChangeOcclusionStateNotification,
            NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification,
            NSWindow.didChangeBackingPropertiesNotification,
        ]
        for name in names {
            observers.append(NotificationCenter.default.addObserver(
                forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.updateDrawableSize() }
                })
        }
        updateDrawableSize()
    }

    override func layout() {
        super.layout()
        updateDrawableSize()
    }

    private func updateDrawableSize() {
        let scale = window?.backingScaleFactor ?? 2
        metalLayer.contentsScale = scale
        let size = CGSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
        if metalLayer.drawableSize != size { metalLayer.drawableSize = size }
        publish()
    }

    private var isVisible: Bool {
        guard let window, !window.isMiniaturized, window.occlusionState.contains(.visible) else { return false }
        return bounds.width >= 1 && bounds.height >= 1
    }

    private func publish() {
        target.set(PreviewTarget(layer: window == nil ? nil : metalLayer, visible: isVisible))
    }

    // MARK: Camera navigation

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func beginDrag(_ event: NSEvent) {
        window?.makeFirstResponder(self)
        dragMode = CameraNavigator.mode(button: event.buttonNumber, modifiers: event.modifierFlags)
        lastDragPoint = convert(event.locationInWindow, from: nil)
        NSCursor.closedHand.push()
    }

    private func continueDrag(_ event: NSEvent) {
        guard let mode = dragMode, let last = lastDragPoint else { return }
        let p = convert(event.locationInWindow, from: nil)
        lastDragPoint = p
        navigator?.drag(mode, dx: p.x - last.x, dy: p.y - last.y, viewSize: bounds.size)
    }

    private func endDrag() {
        if dragMode != nil { NSCursor.pop() }
        dragMode = nil
        lastDragPoint = nil
    }

    override func mouseDown(with event: NSEvent) { beginDrag(event) }
    override func mouseDragged(with event: NSEvent) { continueDrag(event) }
    override func mouseUp(with event: NSEvent) { endDrag() }
    override func rightMouseDown(with event: NSEvent) { beginDrag(event) }
    override func rightMouseDragged(with event: NSEvent) { continueDrag(event) }
    override func rightMouseUp(with event: NSEvent) { endDrag() }
    override func otherMouseDown(with event: NSEvent) { beginDrag(event) }
    override func otherMouseDragged(with event: NSEvent) { continueDrag(event) }
    override func otherMouseUp(with event: NSEvent) { endDrag() }

    override func scrollWheel(with event: NSEvent) {
        navigator?.scroll(dy: event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas)
    }

    override func magnify(with event: NSEvent) {
        navigator?.magnify(event.magnification)
    }

    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers?.lowercased() == "h",
           event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            navigator?.home()
        } else {
            super.keyDown(with: event)
        }
    }

    func detach() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        target.set(PreviewTarget(layer: nil, visible: false))
    }
}
