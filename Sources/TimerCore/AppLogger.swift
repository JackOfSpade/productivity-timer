import Foundation
import os

public enum LogLevel: String, Sendable, Comparable {
    case debug, info, warning, error

    private var rank: Int {
        switch self {
        case .debug: return 0
        case .info: return 1
        case .warning: return 2
        case .error: return 3
        }
    }

    public static func < (lhs: LogLevel, rhs: LogLevel) -> Bool {
        lhs.rank < rhs.rank
    }

    /// Label used in log lines.
    var label: String {
        switch self {
        case .debug: return "DEBUG"
        case .info: return "INFO"
        case .warning: return "WARN"
        case .error: return "ERROR"
        }
    }
}

/// Append-only log file with size-bounded rotation. No file ever exceeds `maxBytes`,
/// so total disk use is at most `maxBytes * (maxArchives + 1)`. Errors are swallowed.
public final class RotatingLogFile: @unchecked Sendable {
    public let url: URL
    public let maxBytes: Int
    public let maxArchives: Int
    private let lock = NSLock()

    public init(url: URL, maxBytes: Int = 1_000_000, maxArchives: Int = 3) {
        self.url = url
        self.maxBytes = max(0, maxBytes)
        self.maxArchives = max(0, maxArchives)
    }

    /// Paths of archives 1...maxArchives (they may not exist).
    public var archiveURLs: [URL] {
        guard maxArchives >= 1 else { return [] }
        return (1...maxArchives).map { archiveURL($0) }
    }

    private func archiveURL(_ index: Int) -> URL {
        let ext = url.pathExtension
        let base = url.deletingPathExtension().lastPathComponent
        let name = ext.isEmpty ? "\(base).\(index)" : "\(base).\(index).\(ext)"
        return url.deletingLastPathComponent().appendingPathComponent(name)
    }

    public func append(_ line: String) {
        guard maxBytes >= 1 else { return }
        // Leave room for the trailing newline; truncate on a character boundary.
        var text = line
        if text.utf8.count > maxBytes - 1 {
            var used = 0
            var kept = String.UnicodeScalarView()
            for scalar in text.unicodeScalars {
                let size = String(scalar).utf8.count
                if used + size > maxBytes - 1 { break }
                used += size
                kept.append(scalar)
            }
            text = String(kept)
        }
        let data = Data((text + "\n").utf8)

        lock.lock()
        defer { lock.unlock() }
        let fm = FileManager.default
        do {
            try fm.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch {
            return
        }
        let size = currentSize(fm)
        if size > 0, size + data.count > maxBytes {
            rotate(fm)
        }
        if !fm.fileExists(atPath: url.path) {
            guard fm.createFile(atPath: url.path, contents: nil) else { return }
        }
        do {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
        } catch {
            return
        }
    }

    private func currentSize(_ fm: FileManager) -> Int {
        let attrs = try? fm.attributesOfItem(atPath: url.path)
        return (attrs?[.size] as? NSNumber)?.intValue ?? 0
    }

    private func rotate(_ fm: FileManager) {
        if maxArchives == 0 {
            try? fm.removeItem(at: url)
            return
        }
        try? fm.removeItem(at: archiveURL(maxArchives))
        if maxArchives >= 2 {
            for i in stride(from: maxArchives - 1, through: 1, by: -1) {
                let from = archiveURL(i)
                guard fm.fileExists(atPath: from.path) else { continue }
                try? fm.moveItem(at: from, to: archiveURL(i + 1))
            }
        }
        try? fm.moveItem(at: url, to: archiveURL(1))
        // If the move failed, make sure the oversized file cannot grow further.
        if fm.fileExists(atPath: url.path) {
            try? fm.removeItem(at: url)
        }
    }
}

public final class AppLogger: @unchecked Sendable {
    public let file: RotatingLogFile?
    public let minimumLevel: LogLevel
    public let mirrorToOSLog: Bool
    private let clock: @Sendable () -> Date
    private let lock = NSLock()
    /// Shared by every log line; only used while holding `lock`.
    private let formatter: ISO8601DateFormatter

    public init(
        file: RotatingLogFile?,
        minimumLevel: LogLevel = .info,
        mirrorToOSLog: Bool = true,
        clock: @escaping @Sendable () -> Date = Date.init
    ) {
        self.file = file
        self.minimumLevel = minimumLevel
        self.mirrorToOSLog = mirrorToOSLog
        self.clock = clock
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        self.formatter = formatter
    }

    public func debug(_ message: @autoclosure () -> String, category: String = "app") {
        log(.debug, message(), category: category)
    }

    public func info(_ message: @autoclosure () -> String, category: String = "app") {
        log(.info, message(), category: category)
    }

    public func warning(_ message: @autoclosure () -> String, category: String = "app") {
        log(.warning, message(), category: category)
    }

    public func error(_ message: @autoclosure () -> String, category: String = "app") {
        log(.error, message(), category: category)
    }

    public func log(
        _ level: LogLevel, _ message: @autoclosure () -> String, category: String = "app"
    ) {
        guard level >= minimumLevel else { return }
        let text = message()
        if let file {
            let stamp = timestamp(clock())
            let escaped = text
                .replacingOccurrences(of: "\r\n", with: "\\n")
                .replacingOccurrences(of: "\n", with: "\\n")
                .replacingOccurrences(of: "\r", with: "\\n")
            file.append("\(stamp) [\(level.label)] [\(category)] \(escaped)")
        }
        if mirrorToOSLog {
            let logger = Logger(subsystem: "ProductivityTimer", category: category)
            switch level {
            case .debug: logger.debug("\(text, privacy: .public)")
            case .info: logger.info("\(text, privacy: .public)")
            case .warning: logger.warning("\(text, privacy: .public)")
            case .error: logger.error("\(text, privacy: .public)")
            }
        }
    }

    private func timestamp(_ date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return formatter.string(from: date)
    }

    public static func defaultLogURL() -> URL {
        let fm = FileManager.default
        let library = fm.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library")
        return library
            .appendingPathComponent("Logs", isDirectory: true)
            .appendingPathComponent("ProductivityTimer", isDirectory: true)
            .appendingPathComponent("app.log")
    }

    public static let shared: AppLogger = {
        let debug = ProcessInfo.processInfo.environment["PRODUCTIVITY_TIMER_DEBUG_LOG"] == "1"
        let file = RotatingLogFile(url: defaultLogURL(), maxBytes: 1_000_000, maxArchives: 3)
        return AppLogger(file: file, minimumLevel: debug ? .debug : .info)
    }()
}
