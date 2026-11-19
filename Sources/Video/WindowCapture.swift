import Combine
import CoreMedia
import CoreVideo
import AppKit
import Foundation
import ScreenCaptureKit

/// A live window as a video source (owner request, 2026-10-31): e.g. a browser playing a
/// YouTube playlist through YouTube's own player. ScreenCaptureKit delivers IOSurface-backed
/// BGRA frames on its queue; the render thread takes the newest one it hasn't shown.
final class WindowCaptureSource: NSObject, VideoSource, SCStreamOutput, @unchecked Sendable {
    private let latest = TryLockBox<(buffer: CVPixelBuffer, serial: UInt64)?>(nil)
    private var serial: UInt64 = 0          // capture queue only
    private var shownSerial: UInt64 = 0     // render thread only

    func newFrame(forHostTime hostTime: CFTimeInterval) -> CVPixelBuffer? {
        guard let frame = latest.tryGet() ?? nil, frame.serial != shownSerial else { return nil }
        shownSerial = frame.serial
        return frame.buffer
    }

    /// `PVJ_CAPTURE_DEBUG=1`: logs size changes and sudden brightness jumps of captured frames.
    private static let debug = ProcessInfo.processInfo.environment["PVJ_CAPTURE_DEBUG"] != nil
    private var debugSize = CGSize.zero
    private var debugLuma: Float = -1

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid, Self.isComplete(sampleBuffer),
              let buffer = sampleBuffer.imageBuffer else { return }
        if Self.debug { debugLog(buffer) }
        serial &+= 1
        latest.set((buffer, serial))
    }

    private func debugLog(_ buffer: CVPixelBuffer) {
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
        let row = CVPixelBufferGetBytesPerRow(buffer)
        var sum: Float = 0
        for y in stride(from: h / 16, to: h, by: max(h / 8, 1)) {
            for x in stride(from: w / 16, to: w, by: max(w / 8, 1)) {
                let p = (base + y * row + x * 4).assumingMemoryBound(to: UInt8.self)
                sum += (Float(p[0]) + Float(p[1]) + Float(p[2])) / 765
            }
        }
        let luma = sum / 64
        let t = String(format: "%.3f", FrameClock.seconds(ticks: FrameClock.now()))
        if CGSize(width: w, height: h) != debugSize {
            FileHandle.standardError.write(Data("capture \(t): size \(w)x\(h)\n".utf8))
            debugSize = CGSize(width: w, height: h)
        }
        if debugLuma >= 0, abs(luma - debugLuma) > 0.25 {
            FileHandle.standardError.write(Data(String(format: "capture %@: brightness jump %.2f → %.2f\n", t, debugLuma, luma).utf8))
        }
        debugLuma = luma
    }

    /// ScreenCaptureKit also sends "idle" frames (nothing changed) without new content.
    private static func isComplete(_ sampleBuffer: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int,
              let status = SCFrameStatus(rawValue: raw) else { return false }
        return status == .complete
    }
}

/// Lists windows and runs one capture at a time (main thread).
@MainActor
final class WindowCapture: NSObject, ObservableObject, SCStreamDelegate {
    struct Window: Identifiable, Equatable {
        let id: CGWindowID
        let app: String
        let title: String
        let size: CGSize
        var label: String { title.isEmpty ? app : "\(app) — \(title)" }
    }

    @Published private(set) var windows: [Window] = []
    @Published private(set) var capturing: Window?
    @Published private(set) var error: String?
    /// macOS hasn't given this build Screen Recording access (shows the Settings button).
    @Published private(set) var needsPermission = false

    private var stream: SCStream?
    private var source: WindowCaptureSource?
    private let queue = DispatchQueue(label: "ParticleVJ.windowCapture", qos: .userInteractive)
    private var scWindows: [CGWindowID: SCWindow] = [:]

    /// Longest side of the captured image (a window on a Retina screen can be 2× its size).
    static let maxSide: CGFloat = 3840

    /// Re-reads the windows on screen (asks for Screen Recording permission the first time).
    func refresh() async {
        // An ad-hoc signed build is a new app to macOS after every rebuild. Asking registers
        // this exact build in the Screen Recording list (a prompt once, Settings after that).
        if !CGPreflightScreenCaptureAccess() {
            needsPermission = !CGRequestScreenCaptureAccess()
        } else {
            needsPermission = false
        }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            let own = Bundle.main.bundleIdentifier
            let usable = content.windows.filter {
                $0.windowLayer == 0 && $0.frame.width >= 200 && $0.frame.height >= 150
                    && $0.owningApplication?.bundleIdentifier != own
            }
            scWindows = Dictionary(uniqueKeysWithValues: usable.map { ($0.windowID, $0) })
            windows = usable.map {
                Window(id: $0.windowID, app: $0.owningApplication?.applicationName ?? "Window",
                       title: $0.title ?? "", size: $0.frame.size)
            }.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
            error = nil
        } catch {
            windows = []
            needsPermission = true
            self.error = "Can't list windows. Turn ParticleVJ on under System Settings → Privacy & Security → Screen & System Audio Recording, then quit and reopen it. (\(error.localizedDescription))"
        }
    }

    /// Opens System Settings at Screen & System Audio Recording.
    static func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Starts capturing a window; returns the source for the render thread (nil on failure).
    func start(_ window: Window) async -> WindowCaptureSource? {
        await stop()
        guard let scWindow = scWindows[window.id] else {
            error = "That window has closed."
            return nil
        }
        return await capture(scWindow, crop: nil, as: window)
    }

    /// Part of one of ParticleVJ's own windows (the YouTube window's video), `crop` in window
    /// points from its top-left corner. Own windows aren't in the Window menu, so it's looked up here.
    func startOwn(windowNumber: CGWindowID, crop: CGRect, label: String) async -> WindowCaptureSource? {
        await stop()
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        } catch {
            needsPermission = true
            self.error = "Can't capture the YouTube window. Turn ParticleVJ on under System Settings → Privacy & Security → Screen & System Audio Recording, then quit and reopen it. (\(error.localizedDescription))"
            return nil
        }
        guard let scWindow = content.windows.first(where: { $0.windowID == windowNumber }) else {
            error = "The YouTube window isn't on screen (it can't be minimized while it's the source)."
            return nil
        }
        return await capture(scWindow, crop: crop,
                             as: Window(id: windowNumber, app: "ParticleVJ", title: label, size: crop.size))
    }

    /// Moves the captured part of the window (own-window captures only).
    func updateCrop(_ crop: CGRect) async {
        guard let stream, let scale = cropScale, crop.width >= 16, crop.height >= 16 else { return }
        try? await stream.updateConfiguration(Self.configuration(size: crop.size, scale: scale, crop: crop))
        capturing = capturing.map { Window(id: $0.id, app: $0.app, title: $0.title, size: crop.size) }
    }

    /// Points-to-pixels of the cropped window being captured (nil for a whole window).
    private var cropScale: CGFloat?

    private static func configuration(size: CGSize, scale: CGFloat, crop: CGRect?) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        let pixels = CGSize(width: size.width * scale, height: size.height * scale)
        let fit = min(1, maxSide / max(pixels.width, pixels.height, 1))
        config.width = max(2, Int((pixels.width * fit).rounded()))
        config.height = max(2, Int((pixels.height * fit).rounded()))
        if let crop { config.sourceRect = crop }
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        config.queueDepth = 5
        config.showsCursor = false
        config.capturesAudio = false
        return config
    }

    private func capture(_ scWindow: SCWindow, crop: CGRect?, as window: Window) async -> WindowCaptureSource? {
        let filter = SCContentFilter(desktopIndependentWindow: scWindow)
        let scale = CGFloat(filter.pointPixelScale)
        let config = Self.configuration(size: crop?.size ?? scWindow.frame.size, scale: scale, crop: crop)
        cropScale = crop == nil ? nil : scale

        let source = WindowCaptureSource()
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        do {
            try stream.addStreamOutput(source, type: .screen, sampleHandlerQueue: queue)
            try await stream.startCapture()
        } catch {
            self.error = "Couldn't capture “\(window.label)”: \(error.localizedDescription)"
            return nil
        }
        self.stream = stream
        self.source = source
        capturing = window
        error = nil
        return source
    }

    func stop() async {
        guard let stream else { return }
        self.stream = nil
        source = nil
        capturing = nil
        try? await stream.stopCapture()
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            guard self.stream === stream else { return }
            self.stream = nil
            self.source = nil
            self.capturing = nil
            self.error = "Window capture stopped: \(error.localizedDescription)"
        }
    }
}
