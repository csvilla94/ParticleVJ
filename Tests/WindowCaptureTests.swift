import XCTest
@testable import ParticleVJ

/// Live window capture as a source (owner request, 2026-10-31).
@MainActor
final class WindowCaptureTests: XCTestCase {
    private final class StubSource: VideoSource {
        func newFrame(forHostTime hostTime: CFTimeInterval) -> CVPixelBuffer? { nil }
    }

    func testShowingALiveWindowReplacesTheFileAndLeavingItStopsTheCapture() async {
        let player = VideoPlayer(registry: ParameterRegistry())
        var stopped = 0
        player.onLeaveLive = { stopped += 1 }
        let source = StubSource()
        player.showLive(source, name: "Safari — Playlist", width: 1280, height: 720)
        XCTAssertTrue(player.info?.isLive ?? false)
        XCTAssertFalse(player.info?.isStill ?? true)
        XCTAssertTrue(player.sourceBox.get() === source)
        XCTAssertFalse(player.isPlaying)

        player.close()
        XCTAssertEqual(stopped, 1)
        XCTAssertNil(player.info)
        player.close()
        XCTAssertEqual(stopped, 1, "only when a live window was showing")
    }

    func testWindowLabels() {
        let w = WindowCapture.Window(id: 1, app: "Google Chrome", title: "Halloween mix - YouTube", size: .zero)
        XCTAssertEqual(w.label, "Google Chrome — Halloween mix - YouTube")
        XCTAssertEqual(WindowCapture.Window(id: 2, app: "Safari", title: "", size: .zero).label, "Safari")
    }
}
