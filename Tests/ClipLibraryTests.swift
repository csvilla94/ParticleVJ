import XCTest
@testable import ParticleVJ

/// Clips folder and link downloads (M4.5).
@MainActor
final class ClipLibraryTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("PVJClips-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    private func file(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try Data("x".utf8).write(to: url)
        return url
    }

    func testImportCopiesClipsWithUniqueNamesAndSkipsOtherFiles() throws {
        let library = ClipLibrary(folder: root.appendingPathComponent("Clips"), ytDLP: nil)
        let clip = try file("night.mov"), still = try file("moon.png"), text = try file("notes.txt")
        XCTAssertEqual(library.importFiles([clip, still, text]).map(\.lastPathComponent), ["night.mov", "moon.png"])
        XCTAssertEqual(library.importFiles([clip]).map(\.lastPathComponent), ["night 2.mov"])
        XCTAssertEqual(Set(library.clips.map(\.lastPathComponent)), ["night.mov", "night 2.mov", "moon.png"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: clip.path), "the original stays where it was")
        XCTAssertTrue(ClipLibrary.isMovie(clip))
        XCTAssertFalse(ClipLibrary.isMovie(still))
    }

    func testDownloadNeedsYTDLPAndAWebLink() {
        let missing = ClipLibrary(folder: root, ytDLP: nil)
        missing.download("https://example.com/v")
        XCTAssertTrue(missing.downloads.isEmpty)
        XCTAssertTrue(missing.lastError?.contains("brew install yt-dlp") ?? false)

        let library = ClipLibrary(folder: root, ytDLP: URL(fileURLWithPath: "/usr/bin/false"))
        library.download("file:///etc/passwd")
        XCTAssertTrue(library.downloads.isEmpty)
        XCTAssertNotNil(library.lastError)
    }

    func testArgumentsAskForOneHardwareDecodableVideoStreamIntoTheFolder() {
        let args = ClipLibrary.ytDLPArguments(url: "https://example.com/v", folder: root)
        XCTAssertEqual(args.last, "https://example.com/v")
        XCTAssertTrue(args.contains("--no-playlist"))
        let format = args[args.firstIndex(of: "-f")! + 1]
        XCTAssertTrue(format.hasPrefix("bv*[vcodec^=avc1]"), "H.264 first")
        XCTAssertTrue(format.contains("hvc1"))
        XCTAssertEqual(args[args.firstIndex(of: "-P")! + 1], root.path)
    }

    func testParsesProgressTitleAndFile() {
        XCTAssertEqual(ClipLibrary.parse("PVJ  42.5%"), .progress(0.425))
        XCTAssertEqual(ClipLibrary.parse("PVJ 100.0%"), .progress(1))
        XCTAssertEqual(ClipLibrary.parse("PVJTITLE Spring - Blender Open Movie"), .title("Spring - Blender Open Movie"))
        XCTAssertEqual(ClipLibrary.parse("PVJFILE /tmp/a [x].mp4"), .file("/tmp/a [x].mp4"))
        XCTAssertNil(ClipLibrary.parse("[youtube] Extracting URL"))
    }

    /// A failing run (here `false`) ends as Failed, not stuck at Running.
    func testAFailedRunIsReported() async throws {
        let library = ClipLibrary(folder: root, ytDLP: URL(fileURLWithPath: "/usr/bin/false"))
        library.download("https://example.com/v")
        XCTAssertEqual(library.downloads.first?.state, .running)
        for _ in 0..<100 where library.downloads.first?.state == .running {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        guard case .failed = library.downloads.first?.state else {
            return XCTFail("state \(String(describing: library.downloads.first?.state))")
        }
    }
}
