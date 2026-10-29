import CoreVideo
import Foundation

/// A source of video frames the render thread can poll without blocking.
/// Implementations hand back IOSurface-backed, Metal-compatible pixel buffers.
protocol VideoSource: AnyObject {
    /// The frame to show at `hostTime` (seconds on the `CACurrentMediaTime` clock),
    /// or nil if there is no newer frame than the last one returned.
    func newFrame(forHostTime hostTime: CFTimeInterval) -> CVPixelBuffer?
}
