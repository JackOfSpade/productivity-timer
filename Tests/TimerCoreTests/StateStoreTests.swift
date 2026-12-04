import XCTest
@testable import TimerCore

final class StateStoreTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func testRoundTrip() throws {
        let store = StateStore(url: dir.appendingPathComponent("sub/state.json"))
        var s = LedgerState(now: t0)
        let task = try s.addTask(name: "Work", ratio: 0.5)
        try s.activate(task.id, at: t0)
        try s.setBalance(123.5, at: t0.addingTimeInterval(7))
        try store.save(s)
        let loaded = store.load(now: t0.addingTimeInterval(100))
        XCTAssertEqual(loaded, s)
        XCTAssertEqual(loaded.tasks.first?.name, "Work")
        XCTAssertEqual(loaded.activeID, task.id)
    }

    func testLastSeenRoundTrip() throws {
        let store = StateStore(url: dir.appendingPathComponent("state.json"))
        var s = LedgerState(now: t0)
        s.lastSeen = t0.addingTimeInterval(42)
        try store.save(s)
        let loaded = store.load(now: t0.addingTimeInterval(1_000))
        XCTAssertEqual(loaded.lastSeen, t0.addingTimeInterval(42))
        XCTAssertEqual(loaded, s)
    }

    func testLegacyFileWithoutLastSeenDecodes() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("state.json")
        let json = """
        {"version": 1, "anchorBalance": 75.5, "anchor": 1700000000, \
        "activeID": "00000000-0000-0000-0000-000000000001", "tasks": []}
        """
        try Data(json.utf8).write(to: url)
        let loaded = StateStore(url: url).load(now: t0.addingTimeInterval(5_000))
        XCTAssertNil(loaded.lastSeen)
        XCTAssertEqual(loaded.version, LedgerState.currentVersion)
        XCTAssertEqual(loaded.anchorBalance, 75.5)
        XCTAssertEqual(loaded.anchor, t0)
        XCTAssertEqual(loaded.activeID, Activity.countdownID)
        XCTAssertTrue(loaded.tasks.isEmpty)
    }

    func testMissingFile() {
        let store = StateStore(url: dir.appendingPathComponent("state.json"))
        XCTAssertEqual(store.load(now: t0), LedgerState(now: t0))
    }

    func testCorruptFileIsRenamed() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("state.json")
        try Data("not json {".utf8).write(to: url)
        let store = StateStore(url: url)
        let s = store.load(now: t0)
        XCTAssertEqual(s, LedgerState(now: t0))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        let backup = dir.appendingPathComponent("state.corrupt-1700000000.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: backup.path))
        XCTAssertEqual(try String(contentsOf: backup, encoding: .utf8), "not json {")
    }

    func testSanitizeDropsInvalid() {
        var s = LedgerState(now: t0)
        let good = Activity(id: UUID(), name: "Good", ratio: 1, kind: .task)
        let dupe = Activity(id: good.id, name: "Dupe", ratio: 1, kind: .task)
        let bad: [Activity] = [
            Activity(id: UUID(), name: "NaN", ratio: .nan, kind: .task),
            Activity(id: UUID(), name: "Big", ratio: 5000, kind: .task),
            Activity(id: UUID(), name: "  ", ratio: 1, kind: .task),
            Activity(id: UUID(), name: "Kind", ratio: 1, kind: .none),
            Activity(id: Activity.countdownID, name: "Builtin", ratio: 1, kind: .task),
        ]
        s.tasks = [good] + bad + [dupe]
        s.activeID = UUID()
        s.anchorBalance = .infinity
        s.version = 7
        s.sanitize()
        XCTAssertEqual(s.tasks, [good])
        XCTAssertEqual(s.activeID, Activity.noneID)
        XCTAssertEqual(s.anchorBalance, 0)
        XCTAssertEqual(s.version, LedgerState.currentVersion)
    }

    func testSanitizeKeepsKnownActive() {
        var s = LedgerState(now: t0)
        let good = Activity(id: UUID(), name: "Good", ratio: 1, kind: .task)
        s.tasks = [good]
        s.activeID = good.id
        s.sanitize()
        XCTAssertEqual(s.activeID, good.id)
    }

    private func names(in directory: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
    }

    func testPruneKeepsNewestBackupsAndLeavesUnrelatedFiles() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let files = [
            "state.corrupt-100.json", "state.corrupt-200.json", "state.corrupt-300.json",
            "state.corrupt-abc.json", "other.json",
        ]
        for file in files {
            try Data(file.utf8).write(to: dir.appendingPathComponent(file))
        }
        let store = StateStore(url: dir.appendingPathComponent("state.json"), maxCorruptBackups: 2)
        XCTAssertEqual(store.maxCorruptBackups, 2)
        store.pruneCorruptBackups()
        XCTAssertEqual(
            try names(in: dir),
            ["other.json", "state.corrupt-200.json", "state.corrupt-300.json",
             "state.corrupt-abc.json"])
    }

    func testPruneOrdersByNumericStampNotByName() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for file in ["state.corrupt-9.json", "state.corrupt-10.json", "state.corrupt-100.json"] {
            try Data(file.utf8).write(to: dir.appendingPathComponent(file))
        }
        let store = StateStore(url: dir.appendingPathComponent("state.json"), maxCorruptBackups: 1)
        store.pruneCorruptBackups()
        XCTAssertEqual(try names(in: dir), ["state.corrupt-100.json"])
    }

    func testNegativeMaxCorruptBackupsIsClampedToZero() throws {
        let store = StateStore(url: dir.appendingPathComponent("state.json"), maxCorruptBackups: -3)
        XCTAssertEqual(store.maxCorruptBackups, 0)
        XCTAssertEqual(StateStore(url: store.url).maxCorruptBackups, 5)
    }

    func testLoadPrunesOlderBackupAfterMovingCorruptFile() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let older = dir.appendingPathComponent("state.corrupt-100.json")
        try Data("old".utf8).write(to: older)
        let url = dir.appendingPathComponent("state.json")
        try Data("not json {".utf8).write(to: url)
        let store = StateStore(url: url, maxCorruptBackups: 1)
        _ = store.load(now: t0)
        XCTAssertEqual(try names(in: dir), ["state.corrupt-1700000000.json"])
        let backup = dir.appendingPathComponent("state.corrupt-1700000000.json")
        XCTAssertEqual(try String(contentsOf: backup, encoding: .utf8), "not json {")
    }

    func testDefaultURL() {
        let url = StateStore.defaultURL()
        XCTAssertEqual(url.lastPathComponent, "state.json")
        XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, "ProductivityTimer")
    }
}
