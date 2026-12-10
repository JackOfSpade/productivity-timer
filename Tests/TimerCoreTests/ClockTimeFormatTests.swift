import XCTest
@testable import TimerCore

final class ClockTimeFormatTests: XCTestCase {
    private let cal = Calendar.current
    private lazy var base = cal.date(
        from: DateComponents(year: 2026, month: 12, day: 10, hour: 9, minute: 15, second: 42))!

    private func hm(_ d: Date?) -> [Int]? {
        d.map { c in
            let x = cal.dateComponents([.month, .day, .hour, .minute, .second], from: c)
            return [x.month!, x.day!, x.hour!, x.minute!, x.second!]
        }
    }

    func testTwelveHourForms() {
        XCTAssertEqual(hm(ClockTimeFormat.parse("2:36 PM", on: base, withDate: false)), [12, 10, 14, 36, 0])
        XCTAssertEqual(hm(ClockTimeFormat.parse("2:36p", on: base, withDate: false)), [12, 10, 14, 36, 0])
        XCTAssertEqual(hm(ClockTimeFormat.parse("2 pm", on: base, withDate: false)), [12, 10, 14, 0, 0])
        XCTAssertEqual(hm(ClockTimeFormat.parse("12:05 am", on: base, withDate: false)), [12, 10, 0, 5, 0])
        XCTAssertEqual(hm(ClockTimeFormat.parse("12:05 PM", on: base, withDate: false)), [12, 10, 12, 5, 0])
    }

    func testTwentyFourHourForms() {
        XCTAssertEqual(hm(ClockTimeFormat.parse("14:36", on: base, withDate: false)), [12, 10, 14, 36, 0])
        XCTAssertEqual(hm(ClockTimeFormat.parse("1436", on: base, withDate: false)), [12, 10, 14, 36, 0])
        XCTAssertEqual(hm(ClockTimeFormat.parse("0:00", on: base, withDate: false)), [12, 10, 0, 0, 0])
    }

    func testRejectsInvalid() {
        for bad in ["", "25:00", "13 pm", "9:60", "abc", "0 am"] {
            XCTAssertNil(ClockTimeFormat.parse(bad, on: base, withDate: false), bad)
        }
        // A date is only accepted where the field shows one.
        XCTAssertNil(ClockTimeFormat.parse("Dec 9, 2:36 PM", on: base, withDate: false))
    }

    func testDates() {
        XCTAssertEqual(hm(ClockTimeFormat.parse("Dec 9, 2:36 PM", on: base, withDate: true)), [12, 9, 14, 36, 0])
        XCTAssertEqual(hm(ClockTimeFormat.parse("12/9 14:36", on: base, withDate: true)), [12, 9, 14, 36, 0])
        // Time alone keeps the day.
        XCTAssertEqual(hm(ClockTimeFormat.parse("8:00 AM", on: base, withDate: true)), [12, 10, 8, 0, 0])
    }

    /// The field shows these exact strings; reading one back must give the same minute.
    func testRoundTripsDisplayedText() {
        let minute = cal.date(bySetting: .second, value: 0, of: base)!
        let timeOnly = minute.formatted(date: .omitted, time: .shortened)
        let withDate = "\(minute.formatted(.dateTime.month(.abbreviated).day())), \(timeOnly)"
        let systemStyle = minute.formatted(.dateTime.month(.abbreviated).day().hour().minute())
        XCTAssertEqual(ClockTimeFormat.parse(timeOnly, on: base, withDate: false), minute, timeOnly)
        XCTAssertEqual(ClockTimeFormat.parse(withDate, on: base, withDate: true), minute, withDate)
        XCTAssertEqual(ClockTimeFormat.parse(systemStyle, on: base, withDate: true), minute, systemStyle)
    }
}
