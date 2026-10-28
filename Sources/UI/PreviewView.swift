import AppKit
import Metal
import QuartzCore
import SwiftUI

/// Hosts the CAMetalLayer the render thread presents into. The view only reports
/// its layer and visibility; it never drives rendering.
struct PreviewView: NSViewRepresentable {
    let target: TryLockBox<PreviewTarget>

    func makeNSView(context: Context) -> PreviewNSView {
        PreviewNSView(target: target)
    }

    func updateNSView(_ nsView: PreviewNSView, context: Context) {}

    static func dismantleNSView(_ nsView: PreviewNSView, coordinator: ()) {
        nsView.detach()
    }
}

final class PreviewNSView: NSView {
    private let target: TryLockBox<PreviewTarget>
    private let metalLayer = CAMetalLayer()
    private var observers: [NSObjectProtocol] = []

    init(target: TryLockBox<PreviewTarget>) {
        self.target = target
        super.init(frame: .zero)
        metalLayer.device = MTLCreateSystemDefaultDevice()
        metalLayer.pixelFormat = Renderer.outputPixelFormat
        metalLayer.framebufferOnly = true
        metalLayer.maximumDrawableCount = 3
        // Don't let presentation pace or block the render thread.
        metalLayer.displaySyncEnabled = false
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

    func detach() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        target.set(PreviewTarget(layer: nil, visible: false))
    }
}
