import CoreGraphics
import CoreVideo
import Foundation
import ImageIO

/// A still image (PNG, JPEG, HEIC, …) as a video source that never advances. The image is
/// decoded once into the same kind of IOSurface-backed BGRA buffer video frames use, so the
/// render thread wraps it zero-copy like any other frame. Transparent areas become black
/// (premultiplied), which drops them out of the particle image.
final class StillImageSource: VideoSource, @unchecked Sendable {
    let width: Int
    let height: Int
    private let buffer: CVPixelBuffer
    private var delivered = false   // render thread only

    /// Decodes on the calling thread; call off the main thread for large images.
    init(url: URL, maxPixelSize: Int = 8192) throws {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw StillImageError.unreadable }
        // Thumbnail API applies the EXIF orientation and caps the size in one step.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else {
            throw StillImageError.unreadable
        }
        width = image.width
        height = image.height

        var pb: CVPixelBuffer?
        let attrs = FileVideoSource.pixelBufferAttributes as CFDictionary
        guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attrs, &pb) == kCVReturnSuccess,
              let pb else { throw StillImageError.allocation }
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: width, height: height,
                                  bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info) else {
            throw StillImageError.allocation
        }
        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        buffer = pb
    }

    /// The image the first time, then nothing (the render thread keeps showing it).
    func newFrame(forHostTime hostTime: CFTimeInterval) -> CVPixelBuffer? {
        guard !delivered else { return nil }
        delivered = true
        return buffer
    }
}

enum StillImageError: LocalizedError {
    case unreadable, allocation
    var errorDescription: String? {
        switch self {
        case .unreadable: return "The image couldn't be read."
        case .allocation: return "Couldn't allocate the image buffer."
        }
    }
}
