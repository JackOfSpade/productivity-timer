import XCTest
@testable import TimerCore

final class HistoryTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

    /// Workout 0–120, then Study from 120 (still running).
    func makeState() throws -> (LedgerState, workout: Activity, study: Activity, sleep: Activity) {
        var s = LedgerState(now: t0)
        let workout = try s.addTask(name: "Workout", ratio: 0.5)
        let study = try s.addTask(name: "Study", ratio: 0.25)
        let sleep = try s.addTask(name: "Sleep", ratio: 0.125)
        try s.activate(workout.id, at: at(0))
        try s.activate(study.id, at: at(120))
        return (s, workout, study, sleep)
    }

    func testTimelineRecordsSwitchesUpToNow() throws {
        let (s, workout, study, _) = try makeState()
        let tl = s.timeline(at: at(240))
        XCTAssertEqual(tl.map(\.activity.id), [workout.id, study.id])
        XCTAssertEqual(tl.map(\.start), [at(0), at(120)])
        XCTAssertEqual(tl.last?.end, at(240))
        XCTAssertEqual(s.balance(at: at(240)), 60 * 60 + 30 * 60, accuracy: 1e-9)
    }

    func testInsertSwitchInRunningSegment() throws {
        // The example from the feature request: forgot to switch to Sleep at 180.
        var (s, workout, study, sleep) = try makeState()
        try s.insertHistorySwitch(at: at(180), to: sleep.id, now: at(240))
        let tl = s.timeline(at: at(240))
        XCTAssertEqual(tl.map(\.activity.id), [workout.id, study.id, sleep.id])
        XCTAssertEqual(tl.map(\.start), [at(0), at(120), at(180)])
        XCTAssertEqual(s.activeID, sleep.id)
        // 120m*0.5 + 60m*0.25 + 60m*0.125
        XCTAssertEqual(s.balance(at: at(240)), (60 + 15 + 7.5) * 60, accuracy: 1e-9)
    }

    func testInsertSwitchInClosedSegment() throws {
        var (s, workout, study, sleep) = try makeState()
        try s.insertHistorySwitch(at: at(60), to: sleep.id, now: at(240))
        XCTAssertEqual(s.timeline(at: at(240)).map(\.activity.id), [workout.id, sleep.id, study.id])
        XCTAssertEqual(s.activeID, study.id)
        XCTAssertEqual(s.balance(at: at(240)), (30 + 7.5 + 30) * 60, accuracy: 1e-9)
    }

    func testInsertSwitchOutsideHistoryThrows() throws {
        var (s, _, _, sleep) = try makeState()
        XCTAssertThrowsError(try s.insertHistorySwitch(at: at(-1), to: sleep.id, now: at(240)))
        XCTAssertThrowsError(try s.insertHistorySwitch(at: at(241), to: sleep.id, now: at(240)))
        XCTAssertThrowsError(try s.insertHistorySwitch(at: at(10), to: UUID(), now: at(240)))
    }

    func testChangeActivityMergesNeighbours() throws {
        var (s, _, study, _) = try makeState()
        try s.setHistoryActivity(study.id, forSegmentStarting: at(0))
        let tl = s.timeline(at: at(240))
        XCTAssertEqual(tl.count, 1)
        XCTAssertEqual(s.anchor, at(0))
        XCTAssertEqual(s.balance(at: at(240)), 60 * 60, accuracy: 1e-9)
    }

    func testChangeRunningSegmentActivity() throws {
        var (s, _, _, sleep) = try makeState()
        try s.setHistoryActivity(sleep.id, forSegmentStarting: at(120))
        XCTAssertEqual(s.activeID, sleep.id)
        XCTAssertEqual(s.anchor, at(120))
        XCTAssertEqual(s.balance(at: at(240)), (60 + 15) * 60, accuracy: 1e-9)
    }

    func testMoveStartBackOverwritesEarlierSegments() throws {
        var (s, workout, study, _) = try makeState()
        try s.moveHistorySegment(startingAt: at(120), to: at(90), now: at(240))
        XCTAssertEqual(s.anchor, at(90))
        XCTAssertEqual(s.balance(at: at(240)), (45 + 37.5) * 60, accuracy: 1e-9)
        // Before the history start it is clamped, so Study takes over everything.
        try s.moveHistorySegment(startingAt: at(90), to: at(-50), now: at(240))
        XCTAssertEqual(s.timeline(at: at(240)).map(\.activity), [study])
        XCTAssertFalse(s.history.contains { $0.activity == workout })
    }

    func testMoveStartLaterLeavesNone() throws {
        var (s, workout, study, _) = try makeState()
        try s.moveHistorySegment(startingAt: at(120), to: at(150), now: at(240))
        let tl = s.timeline(at: at(240))
        XCTAssertEqual(tl.map(\.activity), [workout, Activity.none, study])
        XCTAssertEqual(tl.map(\.start), [at(0), at(120), at(150)])
    }

    func testFirstSegmentStartLaterLeavesNone() throws {
        var (s, workout, _, _) = try makeState()
        try s.moveHistorySegment(startingAt: at(0), to: at(30), now: at(240))
        let tl = s.timeline(at: at(240))
        XCTAssertEqual(tl.map(\.activity.id), [Activity.noneID, workout.id, tl[2].activity.id])
        XCTAssertEqual(s.balance(at: at(240)), (45 + 30) * 60, accuracy: 1e-9)
    }

    func testEndLaterOverwritesFollowingSegments() throws {
        // Workout 0–60, Sleep 60–90, Study 90–now; extend Workout's end to 100.
        var (s, workout, study, sleep) = try makeState()
        try s.insertHistorySwitch(at: at(60), to: sleep.id, now: at(240))
        try s.insertHistorySwitch(at: at(90), to: study.id, now: at(240))
        try s.setHistorySegmentTimes(startingAt: at(0), start: nil, end: at(100), now: at(240))
        let tl = s.timeline(at: at(240))
        XCTAssertEqual(tl.map(\.activity), [workout, study])
        XCTAssertEqual(tl.map(\.start), [at(0), at(100)])
        XCTAssertEqual(s.activeID, study.id)
    }

    func testEndEarlierLeavesNoneGap() throws {
        var (s, workout, study, _) = try makeState()
        try s.setHistorySegmentTimes(startingAt: at(0), start: nil, end: at(60), now: at(240))
        let tl = s.timeline(at: at(240))
        XCTAssertEqual(tl.map(\.activity), [workout, Activity.none, study])
        XCTAssertEqual(tl.map(\.start), [at(0), at(60), at(120)])
        XCTAssertEqual(s.balance(at: at(240)), (30 + 30) * 60, accuracy: 1e-9)
    }

    func testEndEarlierExtendsFollowingNone() throws {
        var (s, workout, study, _) = try makeState()
        try s.insertHistorySwitch(at: at(90), to: Activity.noneID, now: at(240))  // W 0–90, None 90–120
        try s.setHistorySegmentTimes(startingAt: at(0), start: nil, end: at(60), now: at(240))
        let tl = s.timeline(at: at(240))
        XCTAssertEqual(tl.map(\.activity), [workout, Activity.none, study])
        XCTAssertEqual(tl.map(\.start), [at(0), at(60), at(120)])
    }

    func testEndingRunningSegmentEarlyStopsIt() throws {
        var (s, workout, study, _) = try makeState()
        try s.setHistorySegmentTimes(startingAt: at(120), start: nil, end: at(180), now: at(240))
        let tl = s.timeline(at: at(240))
        XCTAssertEqual(tl.map(\.activity.id), [workout.id, study.id, Activity.noneID])
        XCTAssertEqual(s.activeID, Activity.noneID)
        XCTAssertEqual(s.anchor, at(180))
        XCTAssertEqual(s.balance(at: at(300)), (60 + 15) * 60, accuracy: 1e-9)
    }

    func testEndExtendedToNowMakesSegmentRunning() throws {
        var (s, workout, _, _) = try makeState()
        try s.setHistorySegmentTimes(startingAt: at(0), start: nil, end: at(999), now: at(240))
        XCTAssertEqual(s.timeline(at: at(240)).map(\.activity), [workout])
        XCTAssertEqual(s.activeID, workout.id)
    }

    func testBothBoundsAtOnce() throws {
        var (s, workout, study, sleep) = try makeState()
        try s.insertHistorySwitch(at: at(60), to: sleep.id, now: at(240))  // W 0–60, Sl 60–120, St 120–
        try s.setHistorySegmentTimes(startingAt: at(60), start: at(30), end: at(150), now: at(240))
        let tl = s.timeline(at: at(240))
        XCTAssertEqual(tl.map(\.activity), [workout, sleep, study])
        XCTAssertEqual(tl.map(\.start), [at(0), at(30), at(150)])
    }

    func testInvalidTimesThrow() throws {
        var (s, _, _, _) = try makeState()
        let before = s
        // End before start.
        XCTAssertThrowsError(try s.setHistorySegmentTimes(
            startingAt: at(0), start: at(50), end: at(40), now: at(240)))
        // No overlap with the old range.
        XCTAssertThrowsError(try s.setHistorySegmentTimes(
            startingAt: at(0), start: at(130), end: at(140), now: at(240)))
        XCTAssertThrowsError(try s.setHistorySegmentTimes(
            startingAt: at(7), start: at(1), end: nil, now: at(240)))
        XCTAssertEqual(s, before)
    }

    func testRunningSegmentCannotBecomeDeletedTask() throws {
        var (s, workout, _, _) = try makeState()
        try s.deleteTask(workout.id, at: at(240))  // Study stops; None runs from 240
        let before = s
        XCTAssertThrowsError(try s.setHistorySegmentTimes(
            startingAt: at(0), start: nil, end: at(300), now: at(300)))
        XCTAssertEqual(s, before)
    }

    func testDeletedTaskKeepsRatioInHistory() throws {
        var (s, workout, study, sleep) = try makeState()
        try s.deleteTask(workout.id, at: at(240))
        XCTAssertEqual(s.timeline(at: at(240)).first?.activity, workout)
        XCTAssertEqual(s.balance(at: at(240)), 90 * 60, accuracy: 1e-9)
        // Edits elsewhere still use the deleted task's ratio.
        try s.setHistoryActivity(sleep.id, forSegmentStarting: at(120))
        XCTAssertEqual(s.balance(at: at(240)), (60 + 15) * 60, accuracy: 1e-9)
        // Replacing it manually drops it.
        try s.setHistoryActivity(study.id, forSegmentStarting: at(0))
        XCTAssertFalse(s.history.contains { $0.activity == workout })
    }

    func testSetBalanceIsAnAdjustmentThatSurvivesEdits() throws {
        var (s, _, _, sleep) = try makeState()
        try s.setBalance(0, at: at(180))  // earned 75m so far → adjustment -75m
        XCTAssertEqual(s.adjustments.count, 1)
        XCTAssertEqual(s.adjustments[0].delta, -75 * 60, accuracy: 1e-9)
        XCTAssertEqual(s.balance(at: at(180)), 0, accuracy: 1e-9)
        try s.insertHistorySwitch(at: at(150), to: sleep.id, now: at(180))
        // Study 120–150 (7.5m) + Sleep 150–180 (3.75m) instead of Study 120–180 (15m).
        XCTAssertEqual(s.balance(at: at(180)), -3.75 * 60, accuracy: 1e-9)
        try s.removeAdjustment(s.adjustments[0].id)
        XCTAssertEqual(s.balance(at: at(180)), (60 + 7.5 + 3.75) * 60, accuracy: 1e-9)
    }

    func testHistoryEntriesAttachAdjustmentsToTheirSegment() throws {
        var (s, _, study, _) = try makeState()
        try s.setBalance(1000, at: at(180))
        let entries = s.historyEntries(at: at(240))
        // Setting the balance does not split the running Study segment.
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[1].segment.activity, study)
        XCTAssertEqual(entries[1].segment.start, at(120))
        XCTAssertTrue(entries[1].isOpen)
        XCTAssertEqual(entries[0].balanceAfter, 3600, accuracy: 1e-9)
        XCTAssertTrue(entries[0].adjustments.isEmpty)
        // The adjustment sits inside Study, with the balance at that moment.
        XCTAssertEqual(entries[1].adjustments.count, 1)
        XCTAssertEqual(entries[1].adjustments[0].balanceAfter, 1000, accuracy: 1e-9)
        XCTAssertEqual(entries[1].balanceAfter, 1000 + 15 * 60, accuracy: 1e-9)
        XCTAssertEqual(entries[1].balanceAfter, s.balance(at: at(240)), accuracy: 1e-9)
    }

    func testAdjustmentOnBoundaryBelongsToEarlierSegment() throws {
        var (s, _, _, sleep) = try makeState()
        try s.setBalance(0, at: at(180))
        try s.activate(sleep.id, at: at(180))
        let entries = s.historyEntries(at: at(240))
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries[1].adjustments.count, 1)
        XCTAssertEqual(entries[1].balanceAfter, 0, accuracy: 1e-9)
        XCTAssertTrue(entries[2].adjustments.isEmpty)
    }

    func testSetBalanceKeepsSingleRunningSegment() throws {
        var (s, _, _, _) = try makeState()
        try s.setBalance(500, at: at(150))
        try s.setBalance(500, at: at(160))  // no change, still no split
        XCTAssertEqual(s.timeline(at: at(200)).count, 2)
        XCTAssertEqual(s.anchor, at(120))
        XCTAssertEqual(s.balance(at: at(160)), 500, accuracy: 1e-9)
        XCTAssertEqual(s.balance(at: at(200)), 500 + 40 * 60 * 0.25, accuracy: 1e-9)
    }

    func testCompactionFoldsOldHistory() throws {
        var (s, _, study, _) = try makeState()
        let later = at(120).addingTimeInterval(LedgerState.historyRetention + 3600)
        try s.activate(Activity.noneID, at: later)
        let before = s.balance(at: later)
        s.settle(at: later.addingTimeInterval(10))
        XCTAssertEqual(s.history.first?.activity, study)
        XCTAssertEqual(s.balance(at: later), before, accuracy: 1e-6)
    }

    func testLegacyStateGetsEmptyHistory() throws {
        let json = """
        {"version": 1, "anchorBalance": 75.5, "anchor": 1700000000, \
        "activeID": "00000000-0000-0000-0000-000000000002", "tasks": []}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        var s = try decoder.decode(LedgerState.self, from: Data(json.utf8))
        s.sanitize()
        XCTAssertEqual(s.historyBase, 75.5)
        XCTAssertEqual(s.historyStart, t0)
        XCTAssertEqual(s.balance(at: at(10)), 75.5)
    }

    func testSanitizeDropsBrokenHistory() throws {
        var (s, _, _, _) = try makeState()
        s.history[0].end = at(5)  // gap before the running segment
        let balance = s.anchorBalance
        s.sanitize()
        XCTAssertTrue(s.history.isEmpty)
        XCTAssertEqual(s.anchorBalance, balance)
    }
}
