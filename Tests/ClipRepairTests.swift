import XCTest
@testable import ParticleVJ

/// YouTube DASH downloads are spotted by their `ftyp` brand; plain MP4s are left alone.
final class ClipRepairTests: XCTestCase {
    private func file(brand: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        var data = Data([0, 0, 0, 24]) + Data("ftyp".utf8) + Data(brand.utf8)
        data += Data(count: 12)
        try data.write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testSpotsDASH() throws {
        XCTAssertTrue(ClipRepair.needsRepair(try file(brand: "dash")))
    }

    func testLeavesPlainMP4Alone() throws {
        XCTAssertFalse(ClipRepair.needsRepair(try file(brand: "isom")))
        XCTAssertFalse(ClipRepair.needsRepair(try file(brand: "qt  ")))
    }
}
