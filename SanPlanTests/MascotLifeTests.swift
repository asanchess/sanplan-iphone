import XCTest
@testable import SanPlan

final class MascotLifeTests: XCTestCase {
    // MARK: Big expense

    func testBigExpense() {
        XCTAssertTrue(MascotReactions.isBigExpense(2_000_100, history: []))
        XCTAssertFalse(MascotReactions.isBigExpense(1_500_000, history: []))
        XCTAssertTrue(MascotReactions.isBigExpense(400_000, history: [100_000, 100_000]))
        XCTAssertFalse(MascotReactions.isBigExpense(300_000, history: [100_000, 100_000]))
    }

    // MARK: Hidden edge

    func testHiddenEdgeFromFling() {
        let bounds = CGRect(x: 10, y: 50, width: 300, height: 600)
        XCTAssertNil(MascotEdge.pick(predicted: CGPoint(x: 150, y: 300), bounds: bounds))
        XCTAssertEqual(MascotEdge.pick(predicted: CGPoint(x: -100, y: 300), bounds: bounds), .left)
        XCTAssertEqual(MascotEdge.pick(predicted: CGPoint(x: 500, y: 300), bounds: bounds), .right)
        XCTAssertEqual(MascotEdge.pick(predicted: CGPoint(x: 150, y: 900), bounds: bounds), nil)
    }

    func testNightHours() {
        XCTAssertTrue(MascotClock.isNight(hour: 23))
        XCTAssertTrue(MascotClock.isNight(hour: 3))
        XCTAssertFalse(MascotClock.isNight(hour: 7))
        XCTAssertFalse(MascotClock.isNight(hour: 22))
    }
}
