import XCTest
@testable import TimerCore

final class AppLoggerTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private var logURL: URL { dir.appendingPathComponent("app.log") }

    private func makeLogger(
        file: RotatingLogFile, level: LogLevel = .info
    ) -> AppLogger {
        let fixed = t0
        return AppLogger(
            file: file, minimumLevel: level, mirrorToOSLog: false, clock: { fixed })
    }

    private func read(_ url: URL) -> String? {
        try? String(contentsOf: url, encoding: .utf8)
    }

    private func size(_ url: URL) -> Int {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs?[.size] as? NSNumber)?.intValue ?? -1
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    func testLineFormat() {
        let logger = makeLogger(file: RotatingLogFile(url: logURL))
        logger.info("hello", category: "store")
        XCTAssertEqual(read(logURL), "2023-11-14T22:13:20.000Z [INFO] [store] hello\n")
    }

    func testWarningLabel() {
        let logger = makeLogger(file: RotatingLogFile(url: logURL))
        logger.warning("careful", category: "model")
        XCTAssertEqual(read(logURL), "2023-11-14T22:13:20.000Z [WARN] [model] careful\n")
    }

    func testLevelFiltering() {
        let logger = makeLogger(file: RotatingLogFile(url: logURL), level: .warning)
        var evaluated = false
        logger.info({ evaluated = true; return "dropped" }())
        logger.debug("also dropped")
        XCTAssertFalse(evaluated)
        XCTAssertFalse(exists(logURL))
        logger.error("kept")
        XCTAssertEqual(read(logURL), "2023-11-14T22:13:20.000Z [ERROR] [app] kept\n")
        XCTAssertTrue(LogLevel.debug < LogLevel.info)
        XCTAssertTrue(LogLevel.warning < LogLevel.error)
    }

    func testDroppedMessageIsNotEvaluated() {
        let logger = makeLogger(file: RotatingLogFile(url: logURL), level: .warning)
        final class Box: @unchecked Sendable { var hit = false }
        let box = Box()
        func make() -> String { box.hit = true; return "x" }
        logger.info(make())
        XCTAssertFalse(box.hit)
        logger.warning(make())
        XCTAssertTrue(box.hit)
    }

    func testNewlineEscaping() {
        let logger = makeLogger(file: RotatingLogFile(url: logURL))
        logger.info("a\nb", category: "x")
        let content = read(logURL)
        XCTAssertEqual(content, "2023-11-14T22:13:20.000Z [INFO] [x] a\\nb\n")
        XCTAssertEqual(content?.split(separator: "\n").count, 1)
    }

    func testRotationBoundsFilesAndDropsOldest() {
        let file = RotatingLogFile(url: logURL, maxBytes: 100, maxArchives: 2)
        func line(_ i: Int) -> String {
            let prefix = "line-" + (i < 10 ? "0\(i)" : "\(i)") + "-"
            return prefix + String(repeating: "x", count: 29 - prefix.count)
        }
        for i in 0..<20 { file.append(line(i)) }
        let archives = file.archiveURLs
        XCTAssertEqual(archives.map(\.lastPathComponent), ["app.1.log", "app.2.log"])
        XCTAssertLessThanOrEqual(size(logURL), 100)
        XCTAssertGreaterThan(size(logURL), 0)
        for url in archives {
            XCTAssertTrue(exists(url), url.lastPathComponent)
            XCTAssertLessThanOrEqual(size(url), 100)
        }
        XCTAssertFalse(exists(dir.appendingPathComponent("app.3.log")))
        XCTAssertTrue(read(logURL)?.contains(line(19) + "\n") == true)
        let all = [logURL] + archives
        for url in all {
            XCTAssertFalse(read(url)?.contains(line(0)) == true)
        }
    }

    func testOversizedLineIsTruncated() {
        let file = RotatingLogFile(url: logURL, maxBytes: 100, maxArchives: 1)
        file.append(String(repeating: "y", count: 500))
        XCTAssertEqual(size(logURL), 100)
        XCTAssertEqual(read(logURL), String(repeating: "y", count: 99) + "\n")
        // Multi-byte characters are cut on a character boundary.
        let other = RotatingLogFile(url: dir.appendingPathComponent("u.log"), maxBytes: 10)
        other.append(String(repeating: "é", count: 50))
        let text = read(dir.appendingPathComponent("u.log"))
        XCTAssertEqual(text, String(repeating: "é", count: 4) + "\n")
    }

    func testZeroArchivesKeepsOnlyCurrentFile() throws {
        let file = RotatingLogFile(url: logURL, maxBytes: 100, maxArchives: 0)
        XCTAssertTrue(file.archiveURLs.isEmpty)
        for i in 0..<20 { file.append("entry number \(i) padding padding") }
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertEqual(names, ["app.log"])
        XCTAssertLessThanOrEqual(size(logURL), 100)
        XCTAssertTrue(read(logURL)?.hasSuffix("entry number 19 padding padding\n") == true)
    }

    func testStateStoreLogsCorruptFile() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stateURL = dir.appendingPathComponent("state.json")
        try Data("not json {".utf8).write(to: stateURL)
        let logger = makeLogger(file: RotatingLogFile(url: logURL))
        let store = StateStore(url: stateURL, logger: logger)
        _ = store.load(now: t0)
        let content = try XCTUnwrap(read(logURL))
        XCTAssertTrue(content.hasPrefix("2023-11-14T22:13:20.000Z [ERROR] [store] "), content)
        XCTAssertTrue(content.contains("state.corrupt-1700000000.json"), content)
    }

    func testStateStoreLogsFreshStart() {
        let logger = makeLogger(file: RotatingLogFile(url: logURL))
        let store = StateStore(url: dir.appendingPathComponent("state.json"), logger: logger)
        _ = store.load(now: t0)
        XCTAssertTrue(read(logURL)?.contains("[INFO] [store] ") == true)
        XCTAssertTrue(read(logURL)?.contains("starting fresh") == true)
    }
}
