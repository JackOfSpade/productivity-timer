import Foundation

/// Persists `LedgerState` as JSON. Unreadable files are moved aside rather than
/// overwritten so the user's data can be recovered by hand.
public struct StateStore: Sendable {
    public let url: URL
    public let logger: AppLogger?

    public init(url: URL, logger: AppLogger? = nil) {
        self.url = url
        self.logger = logger
    }

    public static func defaultURL() -> URL {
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
                logger?.warning("state sanitized: invalid entries dropped", category: "store")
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
