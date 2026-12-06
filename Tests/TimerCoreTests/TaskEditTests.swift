import XCTest
@testable import TimerCore

final class TaskEditTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

    /// Workout (0.5) 0–60, then Study (0.25) running from 60.
    func makeState() throws -> (LedgerState, workout: Activity, study: Activity) {
        var s = LedgerState(now: t0)
        let workout = try s.addTask(name: "Workout", ratio: 0.5)
        let study = try s.addTask(name: "Study", ratio: 0.25)
        try s.activate(workout.id, at: at(0))
        try s.activate(study.id, at: at(60))
        return (s, workout, study)
    }

    func testRenameInactiveTaskRenamesHistory() throws {
        var (s, workout, _) = try makeState()
        let before = s.balance(at: at(120))
        XCTAssertEqual(before, (30 + 15) * 60, accuracy: 1e-9)
        try s.editTask(workout.id, name: "  Gym  ", ratio: 0.5, at: at(90))
        XCTAssertEqual(s.tasks.first { $0.id == workout.id }?.name, "Gym")
        XCTAssertEqual(s.history.count, 1)
        XCTAssertEqual(s.history.map(\.activity.name), ["Gym"])
        XCTAssertEqual(s.history.map(\.activity.ratio), [0.5])
        XCTAssertEqual(s.timeline(at: at(120)).count, 2)
        XCTAssertEqual(s.balance(at: at(120)), before, accuracy: 1e-9)
    }

    func testRatioChangeOnActiveTaskSplitsAtNow() throws {
        var s = LedgerState(now: t0)
        let task = try s.addTask(name: "Deep work", ratio: 0.5)
        try s.activate(task.id, at: at(0))
        try s.editTask(task.id, name: "Deep work", ratio: 2.0, at: at(60))
        XCTAssertEqual(s.balance(at: at(120)), 30 * 60 + 60 * 2 * 60, accuracy: 1e-9)
        let tl = s.timeline(at: at(120))
        XCTAssertEqual(tl.count, 2)
        XCTAssertEqual(tl.map(\.start), [at(0), at(60)])
        XCTAssertEqual(tl.map(\.activity.ratio), [0.5, 2.0])
        let entries = s.historyEntries(at: at(120))
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0].balanceAfter, 30 * 60, accuracy: 1e-9)
        XCTAssertEqual(entries[1].balanceAfter, 30 * 60 + 60 * 2 * 60, accuracy: 1e-9)
    }

    func testRatioChangeOnInactiveTaskKeepsPastAndAppliesLater() throws {
        var (s, workout, _) = try makeState()
        let before = s.balance(at: at(120))
        try s.editTask(workout.id, name: "Workout", ratio: 3.0, at: at(90))
        XCTAssertEqual(s.history.map(\.activity.ratio), [0.5])
        XCTAssertEqual(s.balance(at: at(120)), before, accuracy: 1e-9)
        try s.activate(workout.id, at: at(120))
        XCTAssertEqual(s.balance(at: at(180)), before + 60 * 3 * 60, accuracy: 1e-9)
    }

    func testNameOnlyEditOfActiveTaskDoesNotSplit() throws {
        var s = LedgerState(now: t0)
        let task = try s.addTask(name: "Reading", ratio: 0.5)
        try s.activate(task.id, at: at(0))
        let anchor = s.anchor
        let count = s.timeline(at: at(60)).count
        try s.editTask(task.id, name: "Books", ratio: 0.5, at: at(60))
        XCTAssertEqual(s.timeline(at: at(60)).count, count)
        XCTAssertEqual(s.timeline(at: at(60)).count, 1)
        XCTAssertEqual(s.anchor, anchor)
        XCTAssertEqual(s.active.name, "Books")
        XCTAssertEqual(s.balance(at: at(120)), 60 * 60, accuracy: 1e-9)
    }

    func testEditErrorsLeaveStateUnchanged() throws {
        var (s, workout, _) = try makeState()
        let copy = s
        func expect(_ error: LedgerError, _ body: () throws -> Void) {
            XCTAssertThrowsError(try body()) { XCTAssertEqual($0 as? LedgerError, error) }
            XCTAssertEqual(s, copy)
        }
        expect(.cannotEditBuiltIn) {
            try s.editTask(Activity.countdownID, name: "X", ratio: 1, at: at(90))
        }
        expect(.cannotEditBuiltIn) {
            try s.editTask(Activity.noneID, name: "X", ratio: 1, at: at(90))
        }
        expect(.unknownActivity) { try s.editTask(UUID(), name: "X", ratio: 1, at: at(90)) }
        expect(.emptyName) { try s.editTask(workout.id, name: "  \n", ratio: 1, at: at(90)) }
        expect(.invalidRatio) { try s.editTask(workout.id, name: "X", ratio: 1001, at: at(90)) }
        expect(.invalidRatio) { try s.editTask(workout.id, name: "X", ratio: .nan, at: at(90)) }
    }

    func testSetHistoryActivityAdoptsNewRatio() throws {
        var s = LedgerState(now: t0)
        let task = try s.addTask(name: "Deep work", ratio: 0.5)
        try s.activate(task.id, at: at(0))
        try s.editTask(task.id, name: "Deep work", ratio: 2.0, at: at(60))
        XCTAssertEqual(s.history.first?.activity.ratio, 0.5)
        try s.setHistoryActivity(task.id, forSegmentStarting: at(0))
        XCTAssertEqual(s.timeline(at: at(120)).count, 1)
        XCTAssertEqual(s.anchor, at(0))
        XCTAssertEqual(s.balance(at: at(120)), 120 * 2 * 60, accuracy: 1e-9)
    }

    func testEditingBalanceKeepsCountdownRunning() throws {
        var s = LedgerState(now: t0)
        s.toggleCountdown(at: at(0))
        try s.setBalance(3600, at: at(10))
        XCTAssertEqual(s.active.kind, .countdown)
        XCTAssertEqual(s.balance(at: at(20)), 3600 - 600, accuracy: 1e-9)
    }
}
