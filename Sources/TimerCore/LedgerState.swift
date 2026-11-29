import Foundation

/// Free-time ledger. The balance is stored as a value at an anchor time plus the
/// active activity's rate, so it can be computed for any instant without ticking.
public struct LedgerState: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var anchorBalance: Double
    public var anchor: Date
    public var activeID: UUID
    public var tasks: [Activity]
    /// The last time the running app confirmed this state (written by autosave and
    /// saves). Optional so state files written before this field existed still decode.
    public var lastSeen: Date?

    public init(now: Date) {
        version = Self.currentVersion
        anchorBalance = 0
        anchor = now
        activeID = Activity.noneID
        tasks = []
        lastSeen = nil
    }

    /// Countdown first, then user tasks, then "none".
    public var allActivities: [Activity] {
        [Activity.countdown] + tasks + [Activity.none]
    }

    /// Looks up an activity by id without materialising `allActivities`.
    public func activity(withID id: UUID) -> Activity? {
        switch id {
        case Activity.countdownID: return Activity.countdown
        case Activity.noneID: return Activity.none
        default: return tasks.first { $0.id == id }
        }
    }

    public var active: Activity {
        activity(withID: activeID) ?? Activity.none
    }

    public func balance(at now: Date) -> Double {
        anchorBalance + active.rate * max(0, now.timeIntervalSince(anchor))
    }

    /// Folds accrued time into `anchorBalance`. The anchor never moves backwards,
    /// so a clock that jumps back does not re-accrue time already counted.
    public mutating func settle(at now: Date) {
        anchorBalance = balance(at: now)
        anchor = max(anchor, now)
    }

    public mutating func activate(_ id: UUID, at now: Date) throws {
        guard activity(withID: id) != nil else { throw LedgerError.unknownActivity }
        if id == active.id { return }
        settle(at: now)
        activeID = id
    }

    /// Settles and switches to None. No-op when None is already active.
    public mutating func stop(at now: Date) {
        guard active.id != Activity.noneID else { return }
        settle(at: now)
        activeID = Activity.noneID
    }

    /// Call once after loading state at launch. If an activity was left running
    /// (the app quit or crashed), it is settled only up to the last confirmed save
    /// (`lastSeen`, clamped to `[anchor, now]`) and None becomes active. Time after
    /// the last confirmed save is not credited because the app may have crashed then.
    /// Returns true if a running activity was stopped.
    @discardableResult
    public mutating func recoverAfterRestart(now: Date) -> Bool {
        guard active.id != Activity.noneID else { return false }
        let end = min(now, max(anchor, lastSeen ?? anchor))
        settle(at: end)
        activeID = Activity.noneID
        return true
    }

    public mutating func toggleCountdown(at now: Date) {
        let target = active.kind == .countdown ? Activity.noneID : Activity.countdownID
        // Both targets are built-ins, so activation cannot fail.
        try? activate(target, at: now)
    }

    @discardableResult
    public mutating func addTask(name: String, ratio: Double) throws -> Activity {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw LedgerError.emptyName }
        guard Activity.isValidRatio(ratio) else { throw LedgerError.invalidRatio }
        let task = Activity(id: UUID(), name: trimmed, ratio: ratio, kind: .task)
        tasks.append(task)
        return task
    }

    public mutating func deleteTask(_ id: UUID, at now: Date) throws {
        guard !Activity.isBuiltIn(id) else { throw LedgerError.cannotDeleteBuiltIn }
        guard let index = tasks.firstIndex(where: { $0.id == id }) else {
            throw LedgerError.unknownActivity
        }
        if activeID == id {
            settle(at: now)
            activeID = Activity.noneID
        }
        tasks.remove(at: index)
    }

    public mutating func setBalance(_ seconds: Double, at now: Date) throws {
        guard seconds.isFinite else { throw LedgerError.invalidBalance }
        anchorBalance = seconds
        anchor = now
    }

    /// Repairs state loaded from disk: drops invalid or duplicate tasks, resets a
    /// non-finite balance, and falls back to "none" if the active id is unknown.
    public mutating func sanitize() {
        var seen = Set<UUID>()
        tasks.removeAll { t in
            !(t.kind == .task
                && Activity.isValidRatio(t.ratio)
                && !t.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !t.isBuiltIn
                && seen.insert(t.id).inserted)
        }
        if !anchorBalance.isFinite { anchorBalance = 0 }
        if activity(withID: activeID) == nil { activeID = Activity.noneID }
        version = Self.currentVersion
    }
}
