import XCTest
@testable import TimerCore

final class LedgerStateTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    func testRates() {
        XCTAssertEqual(Activity.countdown.rate, -1)
        XCTAssertEqual(Activity.none.rate, 0)
        let a = Activity(id: UUID(), name: "x", ratio: 0.5, kind: .task)
        XCTAssertEqual(a.rate, 0.5)
        XCTAssertEqual(Activity.countdownID.uuidString, "00000000-0000-0000-0000-000000000001")
        XCTAssertEqual(Activity.noneID.uuidString, "00000000-0000-0000-0000-000000000002")
    }

    func testInitialState() {
        let s = LedgerState(now: t0)
        XCTAssertEqual(s.activeID, Activity.noneID)
        XCTAssertEqual(s.balance(at: t0.addingTimeInterval(1000)), 0)
        XCTAssertEqual(s.allActivities.map(\.id), [Activity.countdownID, Activity.noneID])
    }

    func testTaskAccrual() throws {
        var s = LedgerState(now: t0)
        let task = try s.addTask(name: "Work", ratio: 0.5)
        XCTAssertEqual(s.activeID, Activity.noneID, "addTask must not change active")
        try s.activate(task.id, at: t0)
        XCTAssertEqual(s.balance(at: t0.addingTimeInterval(600)), 300, accuracy: 1e-9)
    }

    func testCountdownGoesNegative() throws {
        var s = LedgerState(now: t0)
        try s.activate(Activity.countdownID, at: t0)
        XCTAssertEqual(s.balance(at: t0.addingTimeInterval(120)), -120, accuracy: 1e-9)
    }

    func testActivateSettlesPrevious() throws {
        var s = LedgerState(now: t0)
        let task = try s.addTask(name: "Work", ratio: 0.5)
        try s.activate(task.id, at: t0)
        try s.activate(Activity.countdownID, at: t0.addingTimeInterval(100))
        XCTAssertEqual(s.anchorBalance, 50, accuracy: 1e-9)
        XCTAssertEqual(s.balance(at: t0.addingTimeInterval(400)), -250, accuracy: 1e-9)
    }

    func testActivateActiveIsNoOp() throws {
        var s = LedgerState(now: t0)
        try s.activate(Activity.countdownID, at: t0)
        let before = s
        try s.activate(Activity.countdownID, at: t0.addingTimeInterval(50))
        XCTAssertEqual(s, before)
        XCTAssertEqual(s.anchor, t0)
    }

    func testActivateUnknownThrows() {
        var s = LedgerState(now: t0)
        XCTAssertThrowsError(try s.activate(UUID(), at: t0)) {
            XCTAssertEqual($0 as? LedgerError, .unknownActivity)
        }
    }

    func testToggleCountdown() {
        var s = LedgerState(now: t0)
        s.toggleCountdown(at: t0)
        XCTAssertEqual(s.activeID, Activity.countdownID)
        s.toggleCountdown(at: t0.addingTimeInterval(10))
        XCTAssertEqual(s.activeID, Activity.noneID)
        XCTAssertEqual(s.anchorBalance, -10, accuracy: 1e-9)
    }

    func testToggleFromTaskActivatesCountdown() throws {
        var s = LedgerState(now: t0)
        let task = try s.addTask(name: "Work", ratio: 1)
        try s.activate(task.id, at: t0)
        s.toggleCountdown(at: t0.addingTimeInterval(10))
        XCTAssertEqual(s.activeID, Activity.countdownID)
        XCTAssertEqual(s.anchorBalance, 10, accuracy: 1e-9)
    }

    func testDeleteActiveTaskKeepsEarnedTime() throws {
        var s = LedgerState(now: t0)
        let task = try s.addTask(name: "Work", ratio: 2)
        try s.activate(task.id, at: t0)
        try s.deleteTask(task.id, at: t0.addingTimeInterval(30))
        XCTAssertEqual(s.activeID, Activity.noneID)
        XCTAssertTrue(s.tasks.isEmpty)
        XCTAssertEqual(s.balance(at: t0.addingTimeInterval(1000)), 60, accuracy: 1e-9)
    }

    func testDeleteInactiveTaskKeepsActive() throws {
        var s = LedgerState(now: t0)
        let task = try s.addTask(name: "Work", ratio: 2)
        try s.activate(Activity.countdownID, at: t0)
        try s.deleteTask(task.id, at: t0.addingTimeInterval(5))
        XCTAssertEqual(s.activeID, Activity.countdownID)
    }

    func testDeleteErrors() {
        var s = LedgerState(now: t0)
        XCTAssertThrowsError(try s.deleteTask(Activity.countdownID, at: t0)) {
            XCTAssertEqual($0 as? LedgerError, .cannotDeleteBuiltIn)
        }
        XCTAssertThrowsError(try s.deleteTask(Activity.noneID, at: t0)) {
            XCTAssertEqual($0 as? LedgerError, .cannotDeleteBuiltIn)
        }
        XCTAssertThrowsError(try s.deleteTask(UUID(), at: t0)) {
            XCTAssertEqual($0 as? LedgerError, .unknownActivity)
        }
    }

    func testAddTaskValidation() throws {
        var s = LedgerState(now: t0)
        XCTAssertThrowsError(try s.addTask(name: "", ratio: 1)) { XCTAssertEqual($0 as? LedgerError, .emptyName) }
        XCTAssertThrowsError(try s.addTask(name: "  \n ", ratio: 1)) { XCTAssertEqual($0 as? LedgerError, .emptyName) }
        XCTAssertThrowsError(try s.addTask(name: "a", ratio: .nan)) { XCTAssertEqual($0 as? LedgerError, .invalidRatio) }
        XCTAssertThrowsError(try s.addTask(name: "a", ratio: .infinity)) { XCTAssertEqual($0 as? LedgerError, .invalidRatio) }
        XCTAssertThrowsError(try s.addTask(name: "a", ratio: 1001)) { XCTAssertEqual($0 as? LedgerError, .invalidRatio) }
        XCTAssertThrowsError(try s.addTask(name: "a", ratio: -1001)) { XCTAssertEqual($0 as? LedgerError, .invalidRatio) }
        XCTAssertTrue(s.tasks.isEmpty)
        let ok = try s.addTask(name: "  Read  ", ratio: 1000)
        XCTAssertEqual(ok.name, "Read")
        XCTAssertEqual(ok.kind, .task)
        _ = try s.addTask(name: "Zero", ratio: 0)
        _ = try s.addTask(name: "Neg", ratio: -1000)
        XCTAssertEqual(s.tasks.map(\.name), ["Read", "Zero", "Neg"])
    }

    func testSetBalanceMidCountdown() throws {
        var s = LedgerState(now: t0)
        try s.activate(Activity.countdownID, at: t0)
        let t1 = t0.addingTimeInterval(100)
        try s.setBalance(500, at: t1)
        XCTAssertEqual(s.balance(at: t1), 500)
        XCTAssertEqual(s.activeID, Activity.countdownID)
        XCTAssertEqual(s.balance(at: t1.addingTimeInterval(60)), 440, accuracy: 1e-9)
    }

    func testSetBalanceRejectsNonFinite() {
        var s = LedgerState(now: t0)
        XCTAssertThrowsError(try s.setBalance(.nan, at: t0)) { XCTAssertEqual($0 as? LedgerError, .invalidBalance) }
        XCTAssertThrowsError(try s.setBalance(.infinity, at: t0))
        XCTAssertEqual(s, LedgerState(now: t0))
    }

    func testActivityLookup() throws {
        var s = LedgerState(now: t0)
        let task = try s.addTask(name: "Work", ratio: 1)
        XCTAssertEqual(s.activity(withID: Activity.countdownID), .countdown)
        XCTAssertEqual(s.activity(withID: Activity.noneID), Activity.none)
        XCTAssertEqual(s.activity(withID: task.id), task)
        XCTAssertNil(s.activity(withID: UUID()))
        XCTAssertTrue(Activity.countdown.isBuiltIn)
        XCTAssertFalse(task.isBuiltIn)
    }

    func testSetBalanceWithClockBehindAnchorKeepsAnchor() throws {
        var s = LedgerState(now: t0)
        let earlier = t0.addingTimeInterval(-50)
        try s.setBalance(10, at: earlier)
        XCTAssertEqual(s.anchor, t0, "history must stay contiguous")
        XCTAssertEqual(s.balance(at: t0), 10)
    }

    func testStopSettlesAndActivatesNone() throws {
        var s = LedgerState(now: t0)
        let task = try s.addTask(name: "Work", ratio: 0.5)
        try s.activate(task.id, at: t0)
        s.stop(at: t0.addingTimeInterval(200))
        XCTAssertEqual(s.activeID, Activity.noneID)
        XCTAssertEqual(s.anchorBalance, 100, accuracy: 1e-9)
        XCTAssertEqual(s.anchor, t0.addingTimeInterval(200))
        XCTAssertEqual(s.balance(at: t0.addingTimeInterval(5000)), 100, accuracy: 1e-9)
    }

    func testStopWhenNoneIsNoOp() {
        var s = LedgerState(now: t0)
        let before = s
        s.stop(at: t0.addingTimeInterval(500))
        XCTAssertEqual(s, before)
    }

    func testRecoverUsesLastSeen() throws {
        var s = LedgerState(now: t0)
        let task = try s.addTask(name: "Work", ratio: 0.5)
        try s.activate(task.id, at: t0)
        s.lastSeen = t0.addingTimeInterval(100)
        XCTAssertTrue(s.recoverAfterRestart(now: t0.addingTimeInterval(10_000)))
        XCTAssertEqual(s.activeID, Activity.noneID)
        XCTAssertEqual(s.anchorBalance, 50)
        XCTAssertEqual(s.balance(at: t0.addingTimeInterval(20_000)), 50)
    }

    func testRecoverWithoutLastSeenSettlesAtAnchor() throws {
        var s = LedgerState(now: t0)
        try s.setBalance(300, at: t0)
        try s.activate(Activity.countdownID, at: t0)
        XCTAssertNil(s.lastSeen)
        XCTAssertTrue(s.recoverAfterRestart(now: t0.addingTimeInterval(10_000)))
        XCTAssertEqual(s.activeID, Activity.noneID)
        XCTAssertEqual(s.anchorBalance, 300)
        XCTAssertEqual(s.anchor, t0)
    }

    func testRecoverClampsLastSeenToNow() throws {
        var s = LedgerState(now: t0)
        try s.activate(Activity.countdownID, at: t0)
        s.lastSeen = t0.addingTimeInterval(5_000)
        XCTAssertTrue(s.recoverAfterRestart(now: t0.addingTimeInterval(60)))
        XCTAssertEqual(s.activeID, Activity.noneID)
        XCTAssertEqual(s.anchorBalance, -60)
    }

    func testRecoverIgnoresLastSeenBeforeAnchor() throws {
        var s = LedgerState(now: t0)
        try s.activate(Activity.countdownID, at: t0.addingTimeInterval(1_000))
        s.lastSeen = t0
        XCTAssertTrue(s.recoverAfterRestart(now: t0.addingTimeInterval(9_000)))
        XCTAssertEqual(s.activeID, Activity.noneID)
        XCTAssertEqual(s.anchorBalance, 0)
        // The countdown never ran, so the None stretches merge into one running segment.
        XCTAssertEqual(s.anchor, t0)
        XCTAssertEqual(s.timeline(at: t0.addingTimeInterval(9_000)).count, 1)
    }

    func testRecoverWhenNoneIsActiveChangesNothing() {
        var s = LedgerState(now: t0)
        s.lastSeen = t0.addingTimeInterval(10)
        let before = s
        XCTAssertFalse(s.recoverAfterRestart(now: t0.addingTimeInterval(1_000)))
        XCTAssertEqual(s, before)
    }

    func testBackwardsClock() throws {
        var s = LedgerState(now: t0)
        try s.activate(Activity.countdownID, at: t0)
        let t1 = t0.addingTimeInterval(100)
        s.settle(at: t1)
        XCTAssertEqual(s.anchorBalance, -100, accuracy: 1e-9)
        let back = t0.addingTimeInterval(40)
        XCTAssertEqual(s.balance(at: back), s.anchorBalance)
        s.settle(at: back)
        XCTAssertEqual(s.anchor, t1)
        XCTAssertEqual(s.anchorBalance, -100, accuracy: 1e-9)
        XCTAssertEqual(s.balance(at: t1.addingTimeInterval(10)), -110, accuracy: 1e-9)
    }
}
