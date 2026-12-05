import SwiftUI
import XCTest
@testable import ParticleVJ

/// Every control must fit the right panel's column (owner, 2026-12-05: the panel spilled over
/// the preview and off the window's edge when one control asked for more width than it has).
@MainActor
final class PanelWidthTests: XCTestCase {
    /// The column (300) minus the panel's and the box's side padding.
    static let room: CGFloat = 300 - 2 * 12 - 2 * 10

    /// The width it takes when the column offers `room` (more than that overflows).
    private func width<V: View>(_ view: V) -> CGFloat {
        let host = NSHostingController(rootView: view.environmentObject(LiveStats()))
        return host.sizeThatFits(in: CGSize(width: Self.room, height: 2000)).width
    }

    func testEveryControlFitsTheColumn() {
        var tooWide: [String] = []
        for p in ParameterRegistry.definitions where ParamPanel.groups.contains(where: { $0.id == p.id.group }) {
            for modulated in [nil, p.range.upperBound] as [Float?] {
                let w = width(ParamControl(param: p, value: .constant(p.range.upperBound), modulated: modulated))
                if w > Self.room { tooWide.append("\(p.id.rawValue)\(modulated == nil ? "" : " (modulated)"): \(Int(w))") }
            }
        }
        XCTAssertTrue(tooWide.isEmpty, "wider than \(Int(Self.room)) pt: \(tooWide.joined(separator: ", "))")
    }

    /// The measurement itself: a segmented control too wide for the column reports its full width.
    func testMeasurementCatchesAWideSegmentedControl() {
        let wide = Picker("Wide", selection: .constant(0)) {
            ForEach(0..<3) { Text(["Off", "Only people", "Remove people and more"][$0]).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        XCTAssertGreaterThan(width(wide), Self.room)
    }
}
