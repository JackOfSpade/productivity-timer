import XCTest
@testable import TimerCore

final class FormatTests: XCTestCase {
    func testTimeFormat() {
        XCTAssertEqual(TimeFormat.format(0), "00:00")
        XCTAssertEqual(TimeFormat.format(59.9), "00:59")
        XCTAssertEqual(TimeFormat.format(-0.4), "00:00")
        XCTAssertEqual(TimeFormat.format(-754), "-12:34")
        XCTAssertEqual(TimeFormat.format(3723), "1:02:03")
        XCTAssertEqual(TimeFormat.format(43200), "12:00:00")
        XCTAssertEqual(TimeFormat.format(-3600), "-1:00:00")
        XCTAssertEqual(TimeFormat.format(545), "09:05")
        XCTAssertEqual(TimeFormat.format(.nan), "--:--")
        XCTAssertEqual(TimeFormat.format(.infinity), "--:--")
        XCTAssertEqual(TimeFormat.format(1e300), "--:--")
        XCTAssertEqual(TimeFormat.format(-59.9), "-00:59")
    }

    func testTimeParseValid() {
        XCTAssertEqual(TimeFormat.parse("90"), 5400)
        XCTAssertEqual(TimeFormat.parse("1:30"), 90)
        XCTAssertEqual(TimeFormat.parse("1:02:03"), 3723)
        XCTAssertEqual(TimeFormat.parse("-0:45:00"), -2700)
        XCTAssertEqual(TimeFormat.parse(" +5 "), 300)
        XCTAssertEqual(TimeFormat.parse("-0"), 0)
        XCTAssertEqual(TimeFormat.parse("-12:34"), -754)
    }

    func testTimeParseInvalid() {
        for bad in ["", "1:60", "1:2:3:4", "a", "1.5", "--1", ":30", "1:", "+", "-", "1:2:60"] {
            XCTAssertNil(TimeFormat.parse(bad), "should reject \(bad)")
        }
    }

    func testRatioFormat() {
        XCTAssertEqual(RatioFormat.format(0.5), "1 : 0.5")
        XCTAssertEqual(RatioFormat.format(2), "1 : 2")
        XCTAssertEqual(RatioFormat.format(-1.25), "1 : -1.25")
        XCTAssertEqual(RatioFormat.format(0), "1 : 0")
        XCTAssertEqual(RatioFormat.format(1.123456), "1 : 1.1235")
        XCTAssertEqual(RatioFormat.format(-0.00001), "1 : 0")
        XCTAssertEqual(RatioFormat.format(1000), "1 : 1000")
        XCTAssertEqual(RatioFormat.format(.nan), "1 : ?")
    }

    func testRatioParse() {
        XCTAssertEqual(RatioFormat.parse("0.5"), 0.5)
        XCTAssertEqual(RatioFormat.parse(" -2 "), -2)
        XCTAssertEqual(RatioFormat.parse("1000"), 1000)
        XCTAssertNil(RatioFormat.parse("1000.5"))
        XCTAssertNil(RatioFormat.parse("-1001"))
        XCTAssertNil(RatioFormat.parse("abc"))
        XCTAssertNil(RatioFormat.parse(""))
        XCTAssertNil(RatioFormat.parse("nan"))
        XCTAssertNil(RatioFormat.parse("inf"))
        XCTAssertNil(RatioFormat.parse("0,5"))
        for bad in ["0x10", "1e2", "infinity", ".", "1.2.3", "--1", "+-1", "1 0"] {
            XCTAssertNil(RatioFormat.parse(bad), "should reject \(bad)")
        }
        XCTAssertEqual(RatioFormat.parse(".5"), 0.5)
        XCTAssertEqual(RatioFormat.parse("+3"), 3)
        XCTAssertEqual(RatioFormat.parse("2."), 2)
    }

    func testRatioFormatValue() {
        XCTAssertEqual(RatioFormat.formatValue(0.5), "0.5")
        XCTAssertEqual(RatioFormat.formatValue(-1.25), "-1.25")
        XCTAssertEqual(RatioFormat.formatValue(-0.00001), "0")
        XCTAssertEqual(RatioFormat.formatValue(1.123456), "1.1235")
        XCTAssertEqual(RatioFormat.formatValue(.nan), "?")
    }

    func testRatioParseAcceptsDisplayPrefix() {
        XCTAssertEqual(RatioFormat.parse("1 : 0.25"), 0.25)
        XCTAssertEqual(RatioFormat.parse("1:0.25"), 0.25)
        XCTAssertEqual(RatioFormat.parse(" 1 :  -2 "), -2)
        XCTAssertEqual(RatioFormat.parse("1 :+3"), 3)
        XCTAssertEqual(RatioFormat.parse("1:1"), 1)
        for bad in ["2 : 0.5", ": 0.5", "1 : ", "1:", "1 : 1 : 2", "1 : abc", "1 0", "1 : 1001", "1 : - 2", "11 : 2", "1 : ?"] {
            XCTAssertNil(RatioFormat.parse(bad), "should reject \(bad)")
        }
        for r in [0.25, -1.25, 1000, 0, 1.1235] {
            XCTAssertEqual(RatioFormat.parse(RatioFormat.format(r)), r)
            XCTAssertEqual(RatioFormat.parse(RatioFormat.formatValue(r)), r)
        }
    }
}
