import Foundation

/// Free-time ledger. The balance is stored as a value at an anchor time plus the
/// active activity's rate, so it can be computed for any instant without ticking.
public struct LedgerState: Codable, Equatable, Sendable {
    public static let currentVersion = 3

    /// History older than this is folded into `historyBase` and can no longer be edited.
    public static let historyRetention: TimeInterval = 14 * 24 * 3600

    public var version: Int
    public var anchorBalance: Double
    public var anchor: Date
    public var activeID: UUID
    public var tasks: [Activity]
    /// The last time the running app confirmed this state (written by autosave and
    /// saves). Optional so state files written before this field existed still decode.
    public var lastSeen: Date?

    /// Closed segments in time order, contiguous, with the last one ending at `anchor`.
    /// The running segment `[anchor, now)` is implicit (see `timeline(at:)`).
    public var history: [HistorySegment]
    /// Manual balance changes within the retained history.
    public var adjustments: [BalanceAdjustment]
    /// Balance at the start of the retained history. Invariant:
    /// `anchorBalance == historyBase + Σ history.delta + Σ adjustments.delta`.
    public var historyBase: Double
    /// Every bank transaction, oldest first. Kept forever; the banked time is their sum.
    public var bankLog: [BankTransaction]

    public init(now: Date) {
        version = Self.currentVersion
        anchorBalance = 0
        anchor = now
        activeID = Activity.noneID
        tasks = []
        lastSeen = nil
        history = []
        adjustments = []
        historyBase = 0
        bankLog = []
    }

    enum CodingKeys: String, CodingKey {
        case version, anchorBalance, anchor, activeID, tasks, lastSeen
        case history, adjustments, historyBase, bankLog
    }

    /// History fields are optional on disk so version 1 files still load; their
    /// history starts at the saved anchor.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        anchorBalance = try c.decode(Double.self, forKey: .anchorBalance)
        anchor = try c.decode(Date.self, forKey: .anchor)
        activeID = try c.decode(UUID.self, forKey: .activeID)
        tasks = try c.decode([Activity].self, forKey: .tasks)
        lastSeen = try c.decodeIfPresent(Date.self, forKey: .lastSeen)
        history = try c.decodeIfPresent([HistorySegment].self, forKey: .history) ?? []
        adjustments = try c.decodeIfPresent([BalanceAdjustment].self, forKey: .adjustments) ?? []
        historyBase = try c.decodeIfPresent(Double.self, forKey: .historyBase) ?? anchorBalance
        bankLog = try c.decodeIfPresent([BankTransaction].self, forKey: .bankLog) ?? []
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
        if now > anchor {
            history.append(HistorySegment(start: anchor, end: now, activity: active))
            anchor = now
        }
        compactHistory(now: now)
        normalizeHistory(mergeIntoRunning: false)
    }

    public mutating func activate(_ id: UUID, at now: Date) throws {
        guard activity(withID: id) != nil else { throw LedgerError.unknownActivity }
        if id == active.id { return }
        settle(at: now)
        activeID = id
        normalizeHistory()
    }

    /// Settles and switches to None. No-op when None is already active.
    public mutating func stop(at now: Date) {
        guard active.id != Activity.noneID else { return }
        settle(at: now)
        activeID = Activity.noneID
        normalizeHistory()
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
        normalizeHistory()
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

    /// Changes a user task's name and ratio. Nothing is modified when an error is thrown.
    ///
    /// - A ratio change on the running task settles at `now`, so earlier time keeps the
    ///   old ratio and later time earns at the new one.
    /// - A rename also renames the task's history segments; each keeps the ratio it
    ///   was recorded with.
    public mutating func editTask(
        _ id: UUID, name: String, ratio: Double, at now: Date
    ) throws {
        guard !Activity.isBuiltIn(id) else { throw LedgerError.cannotEditBuiltIn }
        guard let index = tasks.firstIndex(where: { $0.id == id }) else {
            throw LedgerError.unknownActivity
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw LedgerError.emptyName }
        guard Activity.isValidRatio(ratio) else { throw LedgerError.invalidRatio }

        let old = tasks[index]
        if activeID == id && old.ratio != ratio {
            settle(at: now)
        }
        tasks[index] = Activity(id: id, name: trimmed, ratio: ratio, kind: .task)
        for i in history.indices where history[i].activity.id == id {
            let seg = history[i].activity
            history[i].activity = Activity(
                id: id, name: trimmed, ratio: seg.ratio, kind: seg.kind)
        }
        normalizeHistory()
    }

    public mutating func deleteTask(_ id: UUID, at now: Date) throws {
        guard !Activity.isBuiltIn(id) else { throw LedgerError.cannotDeleteBuiltIn }
        guard let index = tasks.firstIndex(where: { $0.id == id }) else {
            throw LedgerError.unknownActivity
        }
        if activeID == id {
            settle(at: now)
            activeID = Activity.noneID
            normalizeHistory()
        }
        tasks.remove(at: index)
    }

    public mutating func setBalance(_ seconds: Double, at now: Date) throws {
        guard seconds.isFinite else { throw LedgerError.invalidBalance }
        settle(at: now)
        let delta = seconds - anchorBalance
        if delta != 0 {
            adjustments.append(BalanceAdjustment(at: max(anchor, now), delta: delta))
        }
        // The adjustment is a point event: undo the split settle made so the running
        // activity stays one segment.
        normalizeHistory()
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
        bankLog.removeAll { !$0.isValid }
        if !historyIsValid {
            history = []
            adjustments = []
            historyBase = anchorBalance
        }
        // The stored balance is authoritative; reconcile the base to it.
        let recomputed = historyBase + historyDelta
        if abs(recomputed - anchorBalance) > 1e-6 { historyBase += anchorBalance - recomputed }
        normalizeHistory(mergeIntoRunning: false)
        version = Self.currentVersion
    }

    private var historyIsValid: Bool {
        guard historyBase.isFinite,
            adjustments.allSatisfy({ $0.delta.isFinite }),
            history.allSatisfy({
                $0.start < $0.end && Activity.isValidRatio($0.activity.ratio)
                    && $0.activity.rate.isFinite
            })
        else { return false }
        for (a, b) in zip(history, history.dropFirst()) where a.end != b.start { return false }
        if let last = history.last, last.end != anchor { return false }
        return true
    }
}

// MARK: - History

extension LedgerState {
    private var historyDelta: Double {
        history.reduce(0) { $0 + $1.delta } + adjustments.reduce(0) { $0 + $1.delta }
    }

    /// Start of the retained (editable) history.
    public var historyStart: Date { history.first?.start ?? anchor }

    /// Closed history plus the running segment `[anchor, now]`.
    public func timeline(at now: Date) -> [HistorySegment] {
        history + [HistorySegment(start: anchor, end: max(anchor, now), activity: active)]
    }

    /// Segments in time order, each with the manual changes made during it and the
    /// balance after it. An adjustment on a boundary belongs to the earlier segment.
    public func historyEntries(at now: Date) -> [HistoryEntry] {
        let segments = timeline(at: now)
        let adjusts = adjustments.sorted { $0.at < $1.at }
        var entries: [HistoryEntry] = []
        var balance = historyBase
        var j = 0
        for (i, seg) in segments.enumerated() {
            let isOpen = i == segments.count - 1
            let rate = seg.activity.rate
            var inside: [HistoryEntry.Adjustment] = []
            var applied = 0.0
            while j < adjusts.count, isOpen || adjusts[j].at <= seg.end {
                let a = adjusts[j]
                applied += a.delta
                let elapsed = min(max(0, a.at.timeIntervalSince(seg.start)), seg.duration)
                inside.append(.init(adjustment: a, balanceAfter: balance + rate * elapsed + applied))
                j += 1
            }
            balance += seg.delta + applied
            entries.append(HistoryEntry(
                segment: seg, isOpen: isOpen, balanceAfter: balance, adjustments: inside))
        }
        return entries
    }

    /// Changes the activity of the segment starting at `start`. Changing the running
    /// segment switches the active activity from that segment's start.
    public mutating func setHistoryActivity(
        _ activityID: UUID, forSegmentStarting start: Date
    ) throws {
        guard let activity = activity(withID: activityID) else { throw LedgerError.unknownActivity }
        if start == anchor {
            activeID = activityID
        } else {
            guard let i = history.firstIndex(where: { $0.start == start }) else {
                throw LedgerError.invalidHistoryEdit
            }
            history[i].activity = activity
        }
        normalizeHistory()
    }

    /// Records that `activityID` started at `time`, lasting until the end of the
    /// segment that contains `time`. Use it to fix a forgotten switch.
    public mutating func insertHistorySwitch(
        at time: Date, to activityID: UUID, now: Date
    ) throws {
        guard let activity = activity(withID: activityID) else { throw LedgerError.unknownActivity }
        guard time >= historyStart, time <= max(anchor, now) else {
            throw LedgerError.invalidHistoryEdit
        }
        if time >= anchor {
            if time > anchor {
                history.append(HistorySegment(start: anchor, end: time, activity: active))
                anchor = time
            }
            activeID = activityID
        } else {
            guard let i = history.firstIndex(where: { $0.start <= time && time < $0.end }) else {
                throw LedgerError.invalidHistoryEdit
            }
            if history[i].start == time {
                history[i].activity = activity
            } else {
                var tail = history[i]
                tail.start = time
                tail.activity = activity
                history[i].end = time
                history.insert(tail, at: i + 1)
            }
        }
        normalizeHistory()
    }

    /// Moves the start of the segment starting at `start`. See `setHistorySegmentTimes`.
    public mutating func moveHistorySegment(
        startingAt start: Date, to newStart: Date, now: Date
    ) throws {
        try setHistorySegmentTimes(startingAt: start, start: newStart, end: nil, now: now)
    }

    /// Gives the segment starting at `start` new bounds; nil keeps a bound as it is
    /// (for the running segment, a nil end keeps it running).
    ///
    /// - Growing over neighbours overwrites them; segments covered completely disappear.
    /// - Shrinking either side leaves a None gap rather than moving a neighbour; a
    ///   neighbouring None segment simply absorbs it. Ending the running segment early
    ///   therefore makes None run from the new end until now.
    /// - Bounds are clamped to the retained history and to now. The new range must
    ///   overlap the old one; use `insertHistorySwitch` to place an activity elsewhere.
    public mutating func setHistorySegmentTimes(
        startingAt start: Date, start newStart: Date?, end newEnd: Date?, now: Date
    ) throws {
        var segs = timeline(at: now)
        guard let i = segs.firstIndex(where: { $0.start == start }) else {
            throw LedgerError.invalidHistoryEdit
        }
        let seg = segs[i]
        let limit = segs[segs.count - 1].end
        let s = max(newStart ?? seg.start, historyStart)
        let e = min(newEnd ?? seg.end, limit)
        guard s < e, s < seg.end, e > seg.start else { throw LedgerError.invalidHistoryEdit }
        if s > seg.start { segs = Self.paint(segs, from: seg.start, to: s, with: Activity.none) }
        if e < seg.end { segs = Self.paint(segs, from: e, to: seg.end, with: Activity.none) }
        segs = Self.paint(segs, from: s, to: e, with: seg.activity)
        try applyTimeline(segs)
    }

    /// Replaces the timeline; the last segment becomes the running one, so its
    /// activity must still exist.
    private mutating func applyTimeline(_ segs: [HistorySegment]) throws {
        guard let last = segs.last, activity(withID: last.activity.id) == last.activity else {
            throw LedgerError.invalidHistoryEdit
        }
        history = Array(segs.dropLast())
        anchor = last.start
        activeID = last.activity.id
        normalizeHistory()
    }

    /// Assigns `[from, to)` to `activity`, cutting whatever was there.
    static func paint(
        _ segs: [HistorySegment], from a: Date, to b: Date, with activity: Activity
    ) -> [HistorySegment] {
        guard a < b else { return segs }
        var out: [HistorySegment] = []
        for seg in segs {
            if seg.end <= a || seg.start >= b {
                out.append(seg)
                continue
            }
            if seg.start < a {
                var left = seg
                left.end = a
                out.append(left)
            }
            if seg.end > b {
                var right = seg
                right.start = b
                out.append(right)
            }
        }
        out.append(HistorySegment(start: a, end: b, activity: activity))
        return out.sorted { $0.start < $1.start }
    }

    public mutating func removeAdjustment(_ id: UUID) throws {
        guard let i = adjustments.firstIndex(where: { $0.id == id }) else {
            throw LedgerError.invalidHistoryEdit
        }
        // Removing a bank transfer would leave the bank out of step with free time.
        guard !adjustments[i].kind.isBank else { throw LedgerError.bankAdjustmentLocked }
        adjustments.remove(at: i)
        normalizeHistory()
    }

    /// Folds segments and adjustments that ended before the retention window into
    /// `historyBase`.
    mutating func compactHistory(now: Date) {
        let cutoff = now.addingTimeInterval(-Self.historyRetention)
        while let first = history.first, first.end <= cutoff {
            historyBase += first.delta
            history.removeFirst()
        }
        let start = historyStart
        adjustments.removeAll { a in
            guard a.at < start else { return false }
            historyBase += a.delta
            return true
        }
    }

    /// Drops empty segments, merges neighbours with the same activity and recomputes
    /// `anchorBalance`. With `mergeIntoRunning`, a last closed segment matching the
    /// active activity is folded into the running segment (moving `anchor` back);
    /// `settle` passes false so the anchor only moves forward.
    mutating func normalizeHistory(mergeIntoRunning: Bool = true) {
        var merged: [HistorySegment] = []
        for seg in history where seg.end > seg.start {
            if var last = merged.last, last.activity == seg.activity, last.end == seg.start {
                last.end = seg.end
                merged[merged.count - 1] = last
            } else {
                merged.append(seg)
            }
        }
        if mergeIntoRunning, let last = merged.last, last.activity == active {
            anchor = last.start
            merged.removeLast()
        }
        history = merged
        adjustments.sort { $0.at < $1.at }
        anchorBalance = historyBase + historyDelta
    }
}
