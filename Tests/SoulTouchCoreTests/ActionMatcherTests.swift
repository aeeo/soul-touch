import XCTest
import SoulTouchCore

final class ActionMatcherTests: XCTestCase {
    func testRawContactAndNativeStagesStayIndependent() {
        XCTAssertTrue(ActionMatcher.pressMatches(.light, stage: 0))
        XCTAssertTrue(ActionMatcher.pressMatches(.light, stage: 1))
        XCTAssertFalse(ActionMatcher.pressMatches(.light, stage: 2))
        XCTAssertTrue(ActionMatcher.systemPressMatches(.hard, stage: 2))
        XCTAssertFalse(ActionMatcher.systemPressMatches(.light, stage: 2))
    }
    private func binding(_ id: String, _ operation: GestureOperation, region: String = "any") -> GestureBinding {
        var b = GestureBinding(id: id, fingers: 4, pattern: .tap(count: 1), action: .system(name: "copy"))
        b.trigger = GestureTrigger(fingers: 4, region: region, operations: [operation])
        return b
    }
    func testCrossingForceConditionsAreAmbiguous() {
        let a = binding("raw", GestureOperation(press: .hard))
        let b = binding("system", GestureOperation(systemPress: .hard))
        XCTAssertNotNil(GestureConflict.ambiguousPair([a, b]))
        XCTAssertNil(GestureConflict.best([a, b], region: "center"))
    }
    func testStrictSubsetAndRegionPrecedenceDoNotDependOnFileOrder() {
        let broad = binding("broad", GestureOperation())
        let specific = binding("specific", GestureOperation(press: .hard))
        let local = binding("local", GestureOperation(), region: "center")
        XCTAssertNil(GestureConflict.ambiguousPair([broad, specific, local]))
        for bindings in [[broad, specific], [specific, broad]] {
            XCTAssertEqual(GestureConflict.best(bindings, region: "center")?.id, "specific")
        }
        XCTAssertEqual(GestureConflict.best([specific, local], region: "center")?.id, "local")
    }
    func testDirectionsUseSetSemanticsAndDetectCrossingSets() {
        let a = binding("a", GestureOperation(swipe: true, directions: [.left, .right]))
        let b = binding("b", GestureOperation(swipe: true, directions: [.right, .up]))
        XCTAssertNotNil(GestureConflict.ambiguousPair([a, b]))
        let c = binding("c", GestureOperation(swipe: true, directions: [.right]))
        XCTAssertNil(GestureConflict.ambiguousPair([a, c]))
        XCTAssertEqual(GestureConflict.best([a, c], region: "center")?.id, "c")
        var reversed = a
        reversed.id = "reversed"
        reversed.trigger.operations[0].directions.reverse()
        XCTAssertEqual(a.trigger.canonicalKey, reversed.trigger.canonicalKey)
        XCTAssertNotNil(GestureConflict.ambiguousPair([a, reversed]))
    }
}
