import SwiftUI

/// Picks the part of a captured window to use (owner request, 2026-11-27: Ableton's screen,
/// e.g. a spectrum or the arrangement). A still of the window; drag to draw a box, drag inside
/// it to move it. Remembered per app.
struct RegionPicker: View {
    let image: CGImage
    let appName: String
    let initial: CGRect?
    let done: (_ region: CGRect??) -> Void   // nil: cancelled; .some(nil): whole window

    /// Shares of the window, top-left origin.
    @State private var region: CGRect?
    @State private var dragStart: (point: CGPoint, region: CGRect?, moving: Bool)?

    init(image: CGImage, appName: String, initial: CGRect?, done: @escaping (CGRect??) -> Void) {
        self.image = image
        self.appName = appName
        self.initial = initial
        self.done = done
        _region = State(initialValue: initial)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Pick the part of \(appName) to use").font(.headline)
            Text("Drag a box over it, e.g. a spectrum or oscilloscope, the arrangement or a clip. Drag inside the box to move it. ParticleVJ remembers it for \(appName).")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            GeometryReader { geo in
                let fit = fitted(in: geo.size)
                ZStack(alignment: .topLeading) {
                    Image(decorative: image, scale: 1).resizable().interpolation(.high)
                        .frame(width: fit.width, height: fit.height)
                    if let r = region {
                        let box = CGRect(x: r.minX * fit.width, y: r.minY * fit.height,
                                         width: r.width * fit.width, height: r.height * fit.height)
                        Path { p in
                            p.addRect(CGRect(origin: .zero, size: fit))
                            p.addRect(box)
                        }
                        .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
                        Rectangle().strokeBorder(Color.accentColor, lineWidth: 2)
                            .frame(width: box.width, height: box.height)
                            .offset(x: box.minX, y: box.minY)
                        Text(sizeText(r))
                            .font(.caption.monospacedDigit()).padding(.horizontal, 5).padding(.vertical, 2)
                            .background(Capsule().fill(Color.accentColor))
                            .foregroundStyle(.white)
                            .offset(x: box.minX + 4, y: max(box.minY - 22, 2))
                    }
                }
                .frame(width: fit.width, height: fit.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 1).onChanged { v in drag(v, fit: fit) }
                    .onEnded { _ in dragStart = nil })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(minWidth: 640, minHeight: 400)
            HStack {
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Whole window") { done(.some(nil)) }
                Button("Use this part") { done(.some(region)) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(region == nil)
            }
        }
        .padding(16)
        .frame(idealWidth: 900, idealHeight: 640)
    }

    private func fitted(in size: CGSize) -> CGSize {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let s = min(size.width / w, size.height / h)
        return CGSize(width: w * s, height: h * s)
    }

    private func drag(_ v: DragGesture.Value, fit: CGSize) {
        func unit(_ p: CGPoint) -> CGPoint {
            CGPoint(x: min(max(p.x / fit.width, 0), 1), y: min(max(p.y / fit.height, 0), 1))
        }
        let start = unit(v.startLocation), now = unit(v.location)
        if dragStart == nil {
            dragStart = (start, region, region?.contains(start) ?? false)
        }
        guard let ds = dragStart else { return }
        if ds.moving, let r = ds.region {
            let dx = min(max(now.x - ds.point.x, -r.minX), 1 - r.maxX)
            let dy = min(max(now.y - ds.point.y, -r.minY), 1 - r.maxY)
            region = r.offsetBy(dx: dx, dy: dy)
        } else {
            let r = CGRect(x: min(start.x, now.x), y: min(start.y, now.y),
                           width: abs(now.x - start.x), height: abs(now.y - start.y))
            region = r.width > 0.01 && r.height > 0.01 ? r : nil
        }
    }

    /// "640 × 220" in the window's points.
    private func sizeText(_ r: CGRect) -> String {
        // The still is in pixels; points are close enough at the screen's scale for a label.
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        return "\(Int(r.width * CGFloat(image.width) / scale)) × \(Int(r.height * CGFloat(image.height) / scale))"
    }
}

/// Source box: the region of the captured window (other apps' windows, not YouTube).
struct CaptureRegionControls: View {
    @EnvironmentObject private var capture: WindowCapture
    @EnvironmentObject private var player: VideoPlayer
    @State private var still: CGImage?
    @State private var picking = false

    var body: some View {
        if let window = capture.capturing, window.app != "ParticleVJ", player.info?.isLive == true {
            HStack(spacing: 8) {
                Button {
                    Task {
                        still = await capture.snapshot()
                        picking = still != nil
                    }
                } label: {
                    Label("Region…", systemImage: "crop")
                }
                .help("Use only part of \(window.app)'s window, e.g. a spectrum or the arrangement")
                Text(capture.region == nil ? "Whole window" : "Part of the window (\(Int(window.size.width))×\(Int(window.size.height)))")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                if capture.region != nil {
                    Button("Whole window") { apply(nil) }.font(.caption).buttonStyle(.borderless)
                }
            }
            .sheet(isPresented: $picking) {
                if let still {
                    RegionPicker(image: still, appName: window.app, initial: capture.region) { result in
                        picking = false
                        if let result { apply(result) }
                    }
                }
            }
        }
    }

    private func apply(_ region: CGRect?) {
        Task {
            if let size = await capture.setRegion(region) {
                player.liveResized(width: Int(size.width), height: Int(size.height))
            }
        }
    }
}
