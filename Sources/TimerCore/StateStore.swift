import Foundation

/// Persists `LedgerState` as JSON. Unreadable files are moved aside rather than
/// overwritten so the user's data can be recovered by hand.
public struct StateStore: Sendable {
    public let url: URL
    public let logger: AppLogger?

    /// Number of `<stem>.corrupt-<stamp>.<ext>` backups kept beside the state file.
    public let maxCorruptBackups: Int

    public init(url: URL, logger: AppLogger? = nil, maxCorruptBackups: Int = 5) {
        self.url = url
        self.logger = logger
        self.maxCorruptBackups = max(0, maxCorruptBackups)
    }

    /// Removes all but the newest `maxCorruptBackups` files named
    /// `<stem>.corrupt-<digits>.<ext>` in the state file's directory. Other files are untouched.
    func pruneCorruptBackups() {
        let fm = FileManager.default
        let directory = url.deletingLastPathComponent()
        let ext = url.pathExtension
        let prefix = url.deletingPathExtension().lastPathComponent + ".corrupt-"
        let suffix = ext.isEmpty ? "" : "." + ext
        guard let names = try? fm.contentsOfDirectory(atPath: directory.path) else { return }
        var backups: [(name: String, stamp: UInt64)] = []
        for name in names {
            guard name.hasPrefix(prefix), name.hasSuffix(suffix),
                name.count > prefix.count + suffix.count
            else { continue }
            let digits = name.dropFirst(prefix.count).dropLast(suffix.count)
            guard !digits.isEmpty, digits.allSatisfy({ $0 >= "0" && $0 <= "9" }) else { continue }
            backups.append((name, UInt64(digits) ?? UInt64.max))
        }
        backups.sort { $0.stamp != $1.stamp ? $0.stamp > $1.stamp : $0.name < $1.name }
        var removed = 0
        for backup in backups.dropFirst(maxCorruptBackups) {
            let target = directory.appendingPathComponent(backup.name)
            do {
                try fm.removeItem(at: target)
                removed += 1
            } catch {
                continue
            }
        }
        if removed > 0 {
            logger?.info("pruned \(removed) old corrupt state backup(s)", category: "store")
        }
    }

    /// `PRODUCTIVITY_TIMER_STATE_PATH` overrides the location (for testing a dev build
    /// without touching the real state file).
    public static func defaultURL() -> URL {
        if let path = ProcessInfo.processInfo.environment["PRODUCTIVITY_TIMER_STATE_PATH"],
            !path.isEmpty
        {
            return URL(fileURLWithPath: path)
        }
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base
            .appendingPathComponent("ProductivityTimer", isDirectory: true)
            .appendingPathComponent("state.json")
    }

    public func load(now: Date) -> LedgerState {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else {
            logger?.info("no state file at \(url.path); starting fresh", category: "store")
            return LedgerState(now: now)
        }
        do {
            let data = try Data(contentsOf: url)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .secondsSince1970
            let decoded = try decoder.decode(LedgerState.self, from: data)
            var state = decoded
            state.sanitize()
            if state != decoded {
                // Merging touching segments and float re-summing also change the state;
                // only lost entries are worth a warning.
                let dropped = [
                    ("tasks", decoded.tasks.count - state.tasks.count),
                    ("bank entries", decoded.bankLog.count - state.bankLog.count),
                    ("adjustments", decoded.adjustments.count - state.adjustments.count),
                    ("history segments (reset)", state.history.isEmpty ? decoded.history.count : 0),
                ].filter { $0.1 > 0 }
                if dropped.isEmpty, state.activeID == decoded.activeID {
                    logger?.debug("state normalized on load", category: "store")
                } else {
                    let what = dropped.map { "\($0.1) \($0.0)" }.joined(separator: ", ")
                    logger?.warning(
                        "state sanitized: dropped \(what.isEmpty ? "invalid active task" : what)",
                        category: "store")
                }
            }
            logger?.info(
                "loaded state from \(url.path) (\(state.tasks.count) tasks)", category: "store")
            return state
        } catch {
            let stamp = Int(now.timeIntervalSince1970)
            let backup = url.deletingLastPathComponent()
                .appendingPathComponent("state.corrupt-\(stamp).json")
            try? fm.removeItem(at: backup)
            do {
                try fm.moveItem(at: url, to: backup)
                logger?.error(
                    "state file unreadable (\(error)); moved to \(backup.lastPathComponent)",
                    category: "store")
                pruneCorruptBackups()
            } catch let moveError {
                logger?.error(
                    "state file unreadable (\(error)); backup \(backup.lastPathComponent) failed",
                    category: "store")
                logger?.warning(
                    "could not move corrupt state file: \(moveError.localizedDescription)",
                    category: "store")
            }
            return LedgerState(now: now)
        }
    }

    public func save(_ state: LedgerState) throws {
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
            encoder.dateEncodingStrategy = .secondsSince1970
            try encoder.encode(state).write(to: url, options: .atomic)
            logger?.debug("saved state to \(url.path)", category: "store")
        } catch {
            logger?.error(
                "failed to save state to \(url.path): \(error.localizedDescription)",
                category: "store")
            throw error
        }
    }
}
