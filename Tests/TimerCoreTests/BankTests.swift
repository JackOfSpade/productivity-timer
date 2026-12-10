import XCTest
@testable import TimerCore

final class BankTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

    func wage(_ hourly: Double) -> WageRate {
        WageRate(hourly: hourly, asOf: t0, nextChange: at(60 * 24), source: "test")
    }

    /// 3h of free time, earned by a 1:1 task over 0–180 and then stopped.
    func makeState() throws -> LedgerState {
        var s = LedgerState(now: t0)
        let work = try s.addTask(name: "Work", ratio: 1)
        try s.activate(work.id, at: at(0))
        s.stop(at: at(180))
        return s
    }

    func testBankMovesTimeAndValuesItAtTheWage() throws {
        var s = try makeState()
        try s.bankTime(2 * 3600, rate: wage(12), at: at(200))
        XCTAssertEqual(s.balance(at: at(200)), 3600, accuracy: 1e-9)
        XCTAssertEqual(s.bankedSeconds, 7200, accuracy: 1e-9)
        XCTAssertEqual(s.bankedDollars(at: wage(12)), 24, accuracy: 1e-9)
        XCTAssertEqual(s.adjustments.last?.kind, .bankDeposit)
        XCTAssertEqual(s.adjustments.last?.delta ?? 0, -7200, accuracy: 1e-9)
    }

    func testBankedDollarsFollowTheWageButTimeDoesNot() throws {
        var s = try makeState()
        try s.bankTime(3600, rate: wage(10), at: at(200))
        XCTAssertEqual(s.bankedDollars(at: wage(15)), 15, accuracy: 1e-9)
        // Withdrawing everything at the new wage returns exactly the banked hour.
        try s.withdraw(dollars: 15, rate: wage(15), at: at(210))
        XCTAssertEqual(s.bankedSeconds, 0)
        XCTAssertEqual(s.balance(at: at(210)), 3 * 3600, accuracy: 1e-9)
    }

    func testSpendUsesTodaysWageAndLeavesFreeTime() throws {
        var s = try makeState()
        try s.bankTime(2 * 3600, rate: wage(12), at: at(200))
        let e = try s.spend(dollars: 6, note: "  snack ", rate: wage(12), at: at(210))
        XCTAssertEqual(e.seconds, 1800, accuracy: 1e-9)
        XCTAssertEqual(e.note, "snack")
        XCTAssertEqual(s.bankedSeconds, 5400, accuracy: 1e-9)
        XCTAssertEqual(s.balance(at: at(210)), 3600, accuracy: 1e-9)
        // Spending is not a free-time adjustment.
        XCTAssertEqual(s.adjustments.count, 1)
    }

    func testCannotBankMoreThanFreeTime() throws {
        var s = try makeState()
        XCTAssertThrowsError(try s.bankTime(4 * 3600, rate: wage(12), at: at(200))) {
            XCTAssertEqual($0 as? LedgerError, .notEnoughFreeTime)
        }
        XCTAssertThrowsError(try s.bankTime(0, rate: wage(12), at: at(200))) {
            XCTAssertEqual($0 as? LedgerError, .invalidAmount)
        }
        XCTAssertTrue(s.bankLog.isEmpty)
    }

    func testCannotBankWithNoFreeTime() throws {
        var s = LedgerState(now: t0)
        XCTAssertThrowsError(try s.bankTime(0.5, rate: wage(12), at: at(1))) {
            XCTAssertEqual($0 as? LedgerError, .notEnoughFreeTime)
        }
    }

    func testBankingAllWhileCountingDownTakesWhatIsLeft() throws {
        var s = try makeState()
        s.toggleCountdown(at: at(200))
        // Asked for the balance a moment earlier; the clock has since taken 0.5s.
        let asked = s.balance(at: at(210))
        try s.bankTime(asked, rate: wage(12), at: at(210).addingTimeInterval(0.5))
        XCTAssertEqual(s.bankedSeconds, asked - 0.5, accuracy: 1e-6)
        XCTAssertEqual(s.balance(at: at(210).addingTimeInterval(0.5)), 0, accuracy: 1e-6)
    }

    func testCannotOverspendButRoundedWholeBankIsAllowed() throws {
        var s = try makeState()
        try s.bankTime(1000, rate: wage(11.53), at: at(200))
        let shown = (s.bankedDollars(at: wage(11.53)) * 100).rounded() / 100
        XCTAssertThrowsError(try s.spend(dollars: shown + 0.01, note: "", rate: wage(11.53), at: at(201))) {
            XCTAssertEqual($0 as? LedgerError, .notEnoughBanked)
        }
        try s.spend(dollars: shown, note: "all", rate: wage(11.53), at: at(201))
        XCTAssertEqual(s.bankedSeconds, 0)
    }

    func testBankAdjustmentsCannotBeRemovedFromHistory() throws {
        var s = try makeState()
        try s.bankTime(3600, rate: wage(12), at: at(200))
        let id = try XCTUnwrap(s.adjustments.last?.id)
        XCTAssertThrowsError(try s.removeAdjustment(id)) {
            XCTAssertEqual($0 as? LedgerError, .bankAdjustmentLocked)
        }
    }

    func testBankingKeepsRunningActivityOneSegment() throws {
        var s = LedgerState(now: t0)
        let work = try s.addTask(name: "Work", ratio: 1)
        try s.activate(work.id, at: at(0))
        try s.bankTime(600, rate: wage(12), at: at(60))
        XCTAssertEqual(s.timeline(at: at(90)).count, 1)
        XCTAssertEqual(s.balance(at: at(90)), 90 * 60 - 600, accuracy: 1e-9)
    }

    func testBankSurvivesSaveAndOldFilesLoadEmpty() throws {
        var s = try makeState()
        try s.bankTime(3600, rate: wage(12), at: at(200))
        try s.spend(dollars: 3, note: "tea", rate: wage(12), at: at(201))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let data = try encoder.encode(s)
        XCTAssertEqual(try decoder.decode(LedgerState.self, from: data), s)

        // A file from before the bank: no bankLog, adjustments without kind.
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["bankLog"] = nil
        json["adjustments"] = (json["adjustments"] as? [[String: Any]])?.map {
            var a = $0
            a["kind"] = nil
            return a
        }
        let old = try decoder.decode(
            LedgerState.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertTrue(old.bankLog.isEmpty)
        XCTAssertEqual(old.adjustments.first?.kind, .manual)
    }

    func testSanitizeDropsInvalidTransactions() throws {
        var s = try makeState()
        s.bankLog = [
            BankTransaction(at: t0, kind: .deposit, seconds: 60, hourlyRate: 12),
            BankTransaction(at: t0, kind: .deposit, seconds: .nan, hourlyRate: 12),
            BankTransaction(at: t0, kind: .spend, seconds: 10, hourlyRate: 0),
        ]
        s.sanitize()
        XCTAssertEqual(s.bankLog.count, 1)
    }

    func testMoneyFormatAndParse() {
        XCTAssertEqual(MoneyFormat.format(1234.5), "$1,234.50")
        XCTAssertEqual(MoneyFormat.format(-0.001), "$0.00")
        XCTAssertEqual(MoneyFormat.parse("$1,234.56"), 1234.56)
        XCTAssertEqual(MoneyFormat.parse("12"), 12)
        XCTAssertEqual(MoneyFormat.parse(".5"), 0.5)
        XCTAssertNil(MoneyFormat.parse("1.234"))
        XCTAssertNil(MoneyFormat.parse("-5"))
        XCTAssertNil(MoneyFormat.parse("1e3"))
        XCTAssertNil(MoneyFormat.parse(""))
    }

    func testWageReviewIsDueAfterTheBuffer() {
        let w = WageRate.current
        XCTAssertFalse(w.needsReview(at: w.nextChange))
        XCTAssertTrue(w.needsReview(at: w.nextChange.addingTimeInterval(WageRate.reviewBuffer)))
    }
}
