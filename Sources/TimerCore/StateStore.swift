import Foundation

/// Persists `LedgerState` as JSON. Unreadable files are moved aside rather than
/// overwritten so the user's data can be recovered by hand.
public struct StateStore: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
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
        guard fm.fileExists(atPath: url.path) else { return LedgerState(now: now) }
        do {
            let data = try Data(contentsOf: url)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .secondsSince1970
            var state = try decoder.decode(LedgerState.self, from: data)
            state.sanitize()
            return state
        } catch {
            let stamp = Int(now.timeIntervalSince1970)
            let backup = url.deletingLastPathComponent()
                .appendingPathComponent("state.corrupt-\(stamp).json")
            try? fm.removeItem(at: backup)
            try? fm.moveItem(at: url, to: backup)
            return LedgerState(now: now)
        }
    }

    public func save(_ state: LedgerState) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        encoder.dateEncodingStrategy = .secondsSince1970
        try encoder.encode(state).write(to: url, options: .atomic)
    }
}
