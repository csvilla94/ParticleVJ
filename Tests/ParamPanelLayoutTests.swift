import XCTest
@testable import ParticleVJ

final class ParamPanelLayoutTests: XCTestCase {
    /// Every parameter of the right panel's groups sits in exactly one box, so nothing is lost
    /// or shown twice when parameters are added.
    func testEveryRightPanelParameterIsInExactlyOneBox() {
        let shown = Set(ParamPanel.groups.map(\.id))
        let expected = ParamID.allCases.filter { shown.contains($0.group) }
        let placed = ParamPanel.sections.flatMap(\.ids)
        XCTAssertEqual(placed.count, Set(placed).count, "a parameter appears twice")
        XCTAssertEqual(Set(placed), Set(expected), "missing: \(Set(expected).subtracting(placed)), extra: \(Set(placed).subtracting(expected))")
    }
}
