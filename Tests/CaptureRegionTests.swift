import CoreImage
import XCTest
@testable import ParticleVJ

/// Part of a window as the source (owner request, 2026-11-27: Ableton's screen).
final class CaptureRegionTests: XCTestCase {
    func testRegionIsRememberedPerApp() {
        let d = UserDefaults(suiteName: "CaptureRegionTests")!
        WindowCapture.saveRegion(nil, app: "Live", defaults: d)
        XCTAssertNil(WindowCapture.savedRegion(app: "Live", defaults: d))
        let r = CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.25)
        WindowCapture.saveRegion(r, app: "Live", defaults: d)
        XCTAssertEqual(WindowCapture.savedRegion(app: "Live", defaults: d), r)
        XCTAssertNil(WindowCapture.savedRegion(app: "Safari", defaults: d), "per app")
        WindowCapture.saveRegion(nil, app: "Live", defaults: d)
        XCTAssertNil(WindowCapture.savedRegion(app: "Live", defaults: d), "Whole window forgets it")
    }

    func testRegionBecomesWindowPoints() {
        let p = WindowCapture.points(CGRect(x: 0.25, y: 0.5, width: 0.5, height: 0.25), in: CGSize(width: 1600, height: 1000))
        XCTAssertEqual(p, CGRect(x: 400, y: 500, width: 800, height: 250))
        let tiny = WindowCapture.points(CGRect(x: 0, y: 0, width: 0.001, height: 0.001), in: CGSize(width: 1000, height: 1000))
        XCTAssertEqual(tiny.size, CGSize(width: 16, height: 16), "never smaller than 16 points")
    }

    /// PVJ_LIVE_CAPTURE=<app name>: captures a region of that app's window for real and
    /// saves a frame to PVJ_RENDER_DIR (needs Screen Recording for the test host).
    @MainActor
    func testLiveRegionCapture() async throws {
        guard let app = ProcessInfo.processInfo.environment["PVJ_LIVE_CAPTURE"] else { throw XCTSkip("live only") }
        let capture = WindowCapture()
        await capture.refresh()
        let window = try XCTUnwrap(capture.windows.filter { $0.app.contains(app) }.max { $0.size.width < $1.size.width },
                                   "no \(app) window in \(capture.windows.map(\.label))")
        let saved = WindowCapture.savedRegion(app: window.app)
        defer { WindowCapture.saveRegion(saved, app: window.app) }
        let started = await capture.start(window)
        let source = try XCTUnwrap(started, capture.error ?? "")
        let resized = await capture.setRegion(CGRect(x: 0, y: 0.5, width: 0.6, height: 0.5))
        let size = try XCTUnwrap(resized)
        XCTAssertEqual(size.width, (window.size.width * 0.6).rounded(), accuracy: 2)
        // Wait for a frame at the new size.
        var frame: CVPixelBuffer?
        for _ in 0..<60 {
            try await Task.sleep(nanoseconds: 50_000_000)
            if let f = source.newFrame(forHostTime: 0), abs(CGFloat(CVPixelBufferGetWidth(f)) / CGFloat(CVPixelBufferGetHeight(f)) - size.width / size.height) < 0.05 {
                frame = f
            }
            if frame != nil { break }
        }
        let f = try XCTUnwrap(frame, "no frame with the region's shape")
        if let dir = ProcessInfo.processInfo.environment["PVJ_RENDER_DIR"] {
            let ci = CIImage(cvPixelBuffer: f)
            let ctx = CIContext()
            try ctx.writePNGRepresentation(of: ci, to: URL(fileURLWithPath: dir).appendingPathComponent("region.png"),
                                           format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
            if let still = await capture.snapshot() {
                try ctx.writePNGRepresentation(of: CIImage(cgImage: still), to: URL(fileURLWithPath: dir).appendingPathComponent("window.png"),
                                               format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
            }
        }
        await capture.stop()
    }
}
