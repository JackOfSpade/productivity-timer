import XCTest
@testable import TimerCore

final class FontFitTests: XCTestCase {
    func testMidThreshold() {
        let threshold = 37.3
        let result = FontFit.largest(min: 10, max: 400, tolerance: 0.5) { $0 <= threshold }
        XCTAssertLessThanOrEqual(result, threshold)
        XCTAssertGreaterThan(result, threshold - 0.5)
        XCTAssertTrue(result <= threshold)
    }

    func testAllFitReturnsMax() {
        XCTAssertEqual(FontFit.largest(min: 10, max: 400) { _ in true }, 400)
    }

    func testNoneFitReturnsMin() {
        XCTAssertEqual(FontFit.largest(min: 10, max: 400) { _ in false }, 10)
    }

    func testResultAlwaysFitsForSeveralThresholds() {
        for threshold in [10.5, 12.0, 55.5, 123.456, 399.9] {
            let fits: (Double) -> Bool = { $0 <= threshold }
            let result = FontFit.largest(min: 10, max: 400, tolerance: 0.25, fits: fits)
            XCTAssertTrue(fits(result), "threshold \(threshold) result \(result)")
            XCTAssertGreaterThan(result, threshold - 0.25, "threshold \(threshold)")
        }
    }

    func testThresholdAtMinReturnsMin() {
        XCTAssertEqual(FontFit.largest(min: 10, max: 400) { $0 <= 10 }, 10)
    }
}
