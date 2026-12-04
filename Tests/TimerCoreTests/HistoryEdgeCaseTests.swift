import XCTest
@testable import TimerCore

/// Edge cases for `setHistorySegmentTimes`. Minutes are relative to t0.
final class HistoryEdgeCaseTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

    var s = LedgerState(now: Date(timeIntervalSince1970: 0))
    var a: Activity!  // ratio 1
    var b: Activity!  // ratio 0.5
    var c: Activity!  // ratio 0.25

    /// Builds the timeline from (startMinute, activity) pairs; the last one runs.
    func build(_ parts: [(Double, Activity)]) throws {
        s = LedgerState(now: at(parts[0].0))
        a = try s.addTask(name: "A", ratio: 1)
        b = try s.addTask(name: "B", ratio: 0.5)
        c = try s.addTask(name: "C", ratio: 0.25)
        let lookup = [a!, b!, c!]
        for (minute, activity) in parts {
            let act = activity.kind == .task ? lookup.first { $0.name == activity.name }! : activity
            try s.activate(act.id, at: at(minute))
        }
    }
    let A = Activity(id: UUID(), name: "A", ratio: 1, kind: .task)
    let B = Activity(id: UUID(), name: "B", ratio: 0.5, kind: .task)
    let C = Activity(id: UUID(), name: "C", ratio: 0.25, kind: .task)

    func shape(_ now: Double) -> [String] {
        s.timeline(at: at(now)).map { "\($0.activity.name)@\(Int($0.start.timeIntervalSince(t0) / 60))" }
    }

    /// The balance must always equal base + Σ segments + Σ adjustments.
    func assertConsistent(_ now: Double, file: StaticString = #filePath, line: UInt = #line) {
        let segs = s.timeline(at: at(now))
        let sum = s.historyBase + segs.reduce(0) { $0 + $1.delta } + s.adjustments.reduce(0) { $0 + $1.delta }
        XCTAssertEqual(s.balance(at: at(now)), sum, accuracy: 1e-6, file: file, line: line)
        for (x, y) in zip(segs, segs.dropFirst()) {
            XCTAssertEqual(x.end, y.start, "contiguous", file: file, line: line)
            XCTAssertNotEqual(x.activity, y.activity, "merged", file: file, line: line)
        }
    }

    func edit(_ start: Double, newStart: Double? = nil, newEnd: Double? = nil, now: Double = 300) throws {
        try s.setHistorySegmentTimes(
            startingAt: at(start), start: newStart.map(at), end: newEnd.map(at), now: at(now))
    }

    // MARK: End later

    func testEndPartiallyOverlapsNext() throws {
        try build([(0, A), (60, B), (120, C)])
        try edit(0, newEnd: 90)
        XCTAssertEqual(shape(300), ["A@0", "B@90", "C@120"])
        assertConsistent(300)
    }

    func testEndExactlyCoversNext() throws {
        try build([(0, A), (60, B), (120, C)])
        try edit(0, newEnd: 120)
        XCTAssertEqual(shape(300), ["A@0", "C@120"])
        assertConsistent(300)
    }

    func testEndCoversSeveralSegments() throws {
        try build([(0, A), (30, B), (60, C), (90, B), (120, Activity.none)])
        try edit(0, newEnd: 100)
        XCTAssertEqual(shape(300), ["A@0", "B@100", "None@120"])
        assertConsistent(300)
    }

    func testEndCoveringNextMergesWithSameActivityAfter() throws {
        try build([(0, A), (60, B), (90, A), (120, C)])
        try edit(0, newEnd: 90)
        XCTAssertEqual(shape(300), ["A@0", "C@120"])
        assertConsistent(300)
    }

    func testEndPartiallyOverlapsRunningSegment() throws {
        try build([(0, A), (60, B)])
        try edit(0, newEnd: 100)
        XCTAssertEqual(shape(300), ["A@0", "B@100"])
        XCTAssertEqual(s.activeID, b.id)
        XCTAssertEqual(s.anchor, at(100))
        assertConsistent(300)
    }

    func testEndPastNowClampsAndBecomesRunning() throws {
        try build([(0, A), (60, B)])
        try edit(0, newEnd: 9_999)
        XCTAssertEqual(shape(300), ["A@0"])
        XCTAssertEqual(s.activeID, a.id)
        assertConsistent(400)
    }

    // MARK: End earlier

    func testEndEarlierLeavesNoneBeforeTask() throws {
        try build([(0, A), (60, B), (120, C)])
        try edit(0, newEnd: 30)
        XCTAssertEqual(shape(300), ["A@0", "None@30", "B@60", "C@120"])
        assertConsistent(300)
    }

    func testEndEarlierBeforeNoneExtendsIt() throws {
        try build([(0, A), (60, Activity.none), (120, C)])
        try edit(0, newEnd: 30)
        XCTAssertEqual(shape(300), ["A@0", "None@30", "C@120"])
        assertConsistent(300)
    }

    func testEndEarlierOnNoneSegmentIsNoChange() throws {
        try build([(0, A), (60, Activity.none), (120, C)])
        let before = s
        try edit(60, newEnd: 90)
        XCTAssertEqual(s, before)
    }

    func testEndEarlierOnRunningTaskAfterNoneRunsNoneToNow() throws {
        try build([(0, A), (60, Activity.none), (90, B)])
        try edit(90, newEnd: 150)
        XCTAssertEqual(shape(300), ["A@0", "None@60", "B@90", "None@150"])
        XCTAssertEqual(s.activeID, Activity.noneID)
        XCTAssertEqual(s.timeline(at: at(300)).last?.end, at(300))
        assertConsistent(300)
    }

    func testEndEarlierOnRunningSegmentStopsIt() throws {
        try build([(0, A), (60, B)])
        try edit(60, newEnd: 200)
        XCTAssertEqual(shape(300), ["A@0", "B@60", "None@200"])
        XCTAssertEqual(s.activeID, Activity.noneID)
        assertConsistent(300)
    }

    // MARK: Start

    func testStartEarlierPartiallyOverlapsPrevious() throws {
        try build([(0, A), (60, B), (120, C)])
        try edit(60, newStart: 30)
        XCTAssertEqual(shape(300), ["A@0", "B@30", "C@120"])
        assertConsistent(300)
    }

    func testStartEarlierCoversPreviousAndMergesWithSameBefore() throws {
        try build([(0, B), (30, A), (60, B), (120, C)])
        try edit(60, newStart: 30)
        XCTAssertEqual(shape(300), ["B@0", "C@120"])
        assertConsistent(300)
    }

    func testStartLaterLeavesNoneAfterPrevious() throws {
        try build([(0, A), (60, B), (120, C)])
        try edit(60, newStart: 90)
        XCTAssertEqual(shape(300), ["A@0", "None@60", "B@90", "C@120"])
        assertConsistent(300)
    }

    // MARK: Both / invalid

    func testGrowBothWays() throws {
        try build([(0, A), (60, B), (90, C), (120, A)])
        try edit(60, newStart: 30, newEnd: 150)
        XCTAssertEqual(shape(300), ["A@0", "B@30", "A@150"])
        assertConsistent(300)
    }

    func testShrinkBothWays() throws {
        try build([(0, A), (60, B), (120, C)])
        try edit(60, newStart: 70, newEnd: 110)
        XCTAssertEqual(shape(300), ["A@0", "None@60", "B@70", "None@110", "C@120"])
        assertConsistent(300)
    }

    func testZeroLengthAndInvertedRejected() throws {
        try build([(0, A), (60, B), (120, C)])
        let before = s
        XCTAssertThrowsError(try edit(60, newEnd: 60))
        XCTAssertThrowsError(try edit(60, newStart: 120))
        XCTAssertThrowsError(try edit(60, newStart: 100, newEnd: 80))
        XCTAssertThrowsError(try edit(61, newEnd: 100), "unknown segment")
        XCTAssertEqual(s, before)
    }

    func testUnchangedTimesAreANoOp() throws {
        try build([(0, A), (60, B), (120, C)])
        let before = s
        try edit(60, newStart: 60, newEnd: 120)
        XCTAssertEqual(s, before)
    }

    // MARK: Adjustments

    func testAdjustmentsSurviveOverwrites() throws {
        try build([(0, A), (60, B), (120, C)])
        try s.setBalance(0, at: at(90))  // inside B
        let delta = s.adjustments[0].delta
        try edit(0, newEnd: 120)  // A covers B, including the adjustment's time
        XCTAssertEqual(s.adjustments.count, 1)
        XCTAssertEqual(s.adjustments[0].delta, delta)
        let entries = s.historyEntries(at: at(300))
        XCTAssertEqual(entries[0].adjustments.count, 1, "adjustment now inside A")
        assertConsistent(300)
    }

    // MARK: Deleted tasks

    func testDeletedTaskCannotBecomeRunning() throws {
        try build([(0, A), (60, B), (100, Activity.none)])
        try s.deleteTask(a.id, at: at(100))  // A 0–60, B 60–100, None 100–
        let before = s
        XCTAssertThrowsError(try edit(0, newEnd: 9_999))
        XCTAssertEqual(s, before)
        // Within closed history it is fine.
        try edit(0, newEnd: 80)
        XCTAssertEqual(shape(300), ["A@0", "B@80", "None@100"])
        assertConsistent(300)
    }

    func testStartLaterAfterDeletedTaskLeavesNone() throws {
        try build([(0, A), (60, B), (100, Activity.none)])
        try s.deleteTask(a.id, at: at(100))
        try edit(60, newStart: 70)
        XCTAssertEqual(shape(300), ["A@0", "None@60", "B@70", "None@100"])
        assertConsistent(300)
    }
}

final class HistoryChangeSummaryTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    func at(_ m: Double) -> Date { t0.addingTimeInterval(m * 60) }
    let a = Activity(id: UUID(), name: "A", ratio: 1, kind: .task)
    let b = Activity(id: UUID(), name: "B", ratio: 1, kind: .task)
    let c = Activity(id: UUID(), name: "C", ratio: 1, kind: .task)
    func seg(_ s: Double, _ e: Double, _ act: Activity) -> HistorySegment {
        HistorySegment(start: at(s), end: at(e), activity: act)
    }

    func testReplacedShortenedAndNone() {
        let before = [seg(0, 60, a), seg(60, 90, b), seg(90, 120, c), seg(120, 150, .none)]
        let after = [seg(0, 100, a), seg(100, 120, c), seg(120, 150, .none)]
        let s = HistoryChangeSummary.compare(before: before, after: after, editedStart: at(0))
        XCTAssertEqual(s.replaced, ["B"])
        XCTAssertEqual(s.shortened, ["C"])
        XCTAssertEqual(s.noneDelta, 0)
    }

    func testGapReportsNone() {
        let before = [seg(0, 60, a), seg(60, 120, b)]
        let after = [seg(0, 30, a), seg(30, 60, .none), seg(60, 120, b)]
        let s = HistoryChangeSummary.compare(before: before, after: after, editedStart: at(0))
        XCTAssertEqual(s, { var x = HistoryChangeSummary(); x.noneDelta = 30 * 60; return x }())
    }
}
