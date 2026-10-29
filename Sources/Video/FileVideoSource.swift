import AVFoundation
import CoreVideo

/// Render-thread side of file playback: polls the player items' video outputs for the
/// frame due at a given host time. Decoding happens in VideoToolbox; this only hands
/// over already-decoded IOSurface-backed buffers.
///
/// Gapless looping keeps several copies of the clip queued, each with its own output.
/// Queued copies pre-decode their first frames and can report them as new, so only the
/// output of the item that is actually playing (`activeOutput`) is read.
final class FileVideoSource: VideoSource, @unchecked Sendable {
    /// BGRA, IOSurface-backed and Metal-compatible, so `CVMetalTextureCache` wraps it without a copy.
    static let pixelBufferAttributes: [String: Any] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferMetalCompatibilityKey as String: true,
        kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
    ]

    static func makeOutput() -> AVPlayerItemVideoOutput {
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: pixelBufferAttributes)
        output.suppressesPlayerRendering = true
        return output
    }

    /// Set by the player when its current item changes (on whatever thread AVFoundation
    /// reports it); read by the render thread without blocking.
    let activeOutput = TryLockBox<AVPlayerItemVideoOutput?>(nil)
    private var lastActive: AVPlayerItemVideoOutput?

    /// Render thread only.
    func newFrame(forHostTime hostTime: CFTimeInterval) -> CVPixelBuffer? {
        if let active = activeOutput.tryGet() { lastActive = active }
        guard let output = lastActive else { return nil }
        let itemTime = output.itemTime(forHostTime: hostTime)
        guard itemTime.isValid, output.hasNewPixelBuffer(forItemTime: itemTime) else { return nil }
        return output.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: nil)
    }
}
