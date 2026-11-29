import XCTest
@testable import TimerCore

final class GridFitTests: XCTestCase {
    func testNoTasks() {
        let fit = GridFit.bestFit(count: 0, width: 300, height: 200, spacing: 8)
        XCTAssertEqual(fit.columns, 0)
        XCTAssertEqual(fit.side, 0)
        XCTAssertEqual(GridFit.bestFit(count: -3, width: 300, height: 200, spacing: 8).columns, 0)
    }

    func testSingleTaskLimitedByHeight() {
        let fit = GridFit.bestFit(count: 1, width: 300, height: 200, spacing: 8)
        XCTAssertEqual(fit.columns, 1)
        XCTAssertEqual(fit.side, 200, accuracy: 1e-9)
    }

    func testWideAreaUsesOneRow() {
        let fit = GridFit.bestFit(count: 5, width: 900, height: 220, spacing: 8)
        XCTAssertEqual(fit.columns, 5)
        XCTAssertEqual(fit.side, 173.6, accuracy: 1e-9)
    }

    func testSquareAreaTwoByTwo() {
        let fit = GridFit.bestFit(count: 4, width: 400, height: 400, spacing: 0)
        XCTAssertEqual(fit.columns, 2)
        XCTAssertEqual(fit.side, 200, accuracy: 1e-9)
    }

    func testTallAreaUsesOneColumn() {
        let fit = GridFit.bestFit(count: 3, width: 100, height: 1000, spacing: 0)
        XCTAssertEqual(fit.columns, 1)
        XCTAssertEqual(fit.side, 100, accuracy: 1e-9)
    }

    func testTooSmallAreaGivesZeroSide() {
        let fit = GridFit.bestFit(count: 3, width: -50, height: 4, spacing: 8)
        XCTAssertEqual(fit.side, 0)
        XCTAssertGreaterThanOrEqual(fit.columns, 1)
        XCTAssertEqual(GridFit.bestFit(count: 2, width: 100, height: -10, spacing: 8).side, 0)
    }
}
