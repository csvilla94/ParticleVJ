import CoreVideo
import Foundation

/// Debug aid for clips made by `Tools/make-test-video.sh`: reads the frame number stamped
/// into each decoded frame and logs how many source frames were shown, repeated, or
/// skipped. Enabled only when the `PVJ_VIDEO_DIAG` environment variable is set; it does a
/// small CPU read of the decoded buffer, so it stays off in normal use.
final class VideoFrameDiagnostics {
    static let enabled = ProcessInfo.processInfo.environment["PVJ_VIDEO_DIAG"] != nil

    private var last: Int?
    private var shown = 0, repeats = 0, skips = 0, skippedFrames = 0, wraps = 0
    private var windowStart = FrameClock.now()

    /// Call once per output frame with the buffer shown in it, and whether it was new.
    func record(_ buffer: CVPixelBuffer, isNew: Bool) {
        guard isNew else {
            repeats += 1
            flushIfDue()
            return
        }
        let n = Self.frameNumber(buffer)
        if let last {
            if n == last { repeats += 1 }
            else if n < last { wraps += 1; note("jump back #\(last) -> #\(n)") }
            else if n - last > 1 { skips += 1; skippedFrames += n - last - 1; note("skip #\(last) -> #\(n)") }
        }
        shown += 1
        last = n
        flushIfDue()
    }

    private func flushIfDue() {
        let now = FrameClock.now()
        let elapsed = FrameClock.seconds(ticks: now - windowStart)
        guard elapsed >= 5 else { return }
        let message = String(format: "%.1f s: %d new frames (%.2f/s), %d repeats, %d skips (%d frames), %d loop wraps, last #%d",
                             elapsed, shown, Double(shown) / elapsed, repeats, skips, skippedFrames, wraps, last ?? -1)
        FileHandle.standardError.write(Data("[video-diag] \(message)\n".utf8))
        shown = 0; repeats = 0; skips = 0; skippedFrames = 0; wraps = 0
        windowStart = now
    }

    private func note(_ text: String) {
        FileHandle.standardError.write(Data("[video-diag] \(text)\n".utf8))
    }

    /// Frame number from the 16 blocks across the vertical middle (bit 0 at the left).
    static func frameNumber(_ buffer: CVPixelBuffer) -> Int {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return -1 }
        let width = CVPixelBufferGetWidth(buffer)
        let row = base.advanced(by: CVPixelBufferGetBytesPerRow(buffer) * (CVPixelBufferGetHeight(buffer) / 2))
            .assumingMemoryBound(to: UInt8.self)
        let block = width / 16
        var n = 0
        for bit in 0..<16 where row[(bit * block + block / 2) * 4 + 1] > 128 { n |= 1 << bit }
        return n
    }
}
