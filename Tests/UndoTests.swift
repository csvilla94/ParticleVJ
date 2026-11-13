import XCTest
@testable import ParticleVJ

/// Undo / redo of control changes (owner request, 2026-11-12).
@MainActor
final class UndoTests: XCTestCase {
    private var clock = Date(timeIntervalSince1970: 1000)

    private func make() -> (ParameterRegistry, UndoManager) {
        let registry = ParameterRegistry()
        let undo = UndoManager()
        undo.groupsByEvent = false   // no run loop turning here; the registry groups each step
        registry.undoManager = undo
        registry.now = { [unowned self] in clock }
        return (registry, undo)
    }

    private func change(_ undo: UndoManager, after seconds: TimeInterval, _ body: () -> Void) {
        clock += seconds
        body()
    }

    func testAGestureUndoesAsOneStepAndRedoes() {
        let (registry, undo) = make()
        // A slider drag: many changes 50 ms apart.
        for v in stride(from: Float(2), through: 5, by: 0.5) {
            change(undo, after: 0.05) { registry.set(.particleSize, v) }
        }
        // A separate change two seconds later.
        change(undo, after: 2) { registry.set(.bloomAmount, 0.7) }
        XCTAssertEqual(registry.value(.particleSize), 5)

        undo.undo()
        XCTAssertEqual(registry.value(.bloomAmount), 0)
        XCTAssertEqual(registry.value(.particleSize), 5)
        undo.undo()
        XCTAssertEqual(registry.value(.particleSize), ParameterRegistry.definition(.particleSize).defaultValue)
        XCTAssertFalse(undo.canUndo)

        undo.redo()
        XCTAssertEqual(registry.value(.particleSize), 5)
        undo.redo()
        XCTAssertEqual(registry.value(.bloomAmount), 0.7)
        XCTAssertFalse(undo.canRedo)
    }

    func testPresetLoadAndResetAllAreUndoable() {
        let (registry, undo) = make()
        change(undo, after: 1) { registry.set([.particleSize: 6, .bloomAmount: 0.4]) }
        change(undo, after: 1) { registry.resetAll() }
        undo.undo()
        XCTAssertEqual(registry.value(.particleSize), 6)
        XCTAssertEqual(registry.value(.bloomAmount), 0.4)
    }
}
