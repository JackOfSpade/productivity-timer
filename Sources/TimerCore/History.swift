import Foundation

/// A closed stretch of time spent on one activity. The activity is a snapshot, so a
/// deleted task keeps its name and ratio in history until the segment is edited.
public struct HistorySegment: Codable, Equatable, Sendable, Identifiable {
    public var start: Date
    public var end: Date
    public var activity: Activity

    public init(start: Date, end: Date, activity: Activity) {
        self.start = start
        self.end = end
        self.activity = activity
    }

    /// Segment starts are unique within a timeline, so they double as identity.
    public var id: Date { start }

    public var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }

    /// Change in balance over this segment.
    public var delta: Double { activity.rate * duration }
}

/// What caused a balance adjustment.
public enum AdjustmentKind: String, Codable, Sendable {
    /// "Set balance". Can be removed from history.
    case manual
    /// Free time moved into the bank. Undone only by withdrawing.
    case bankDeposit
    /// Banked time moved back into free time.
    case bankWithdrawal

    public var isBank: Bool { self != .manual }
}

/// A balance change outside the timeline ("set balance", bank transfers), stored as a
/// delta so that editing earlier history still shifts the current balance.
public struct BalanceAdjustment: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public var at: Date
    public var delta: Double
    public var kind: AdjustmentKind

    public init(id: UUID = UUID(), at: Date, delta: Double, kind: AdjustmentKind = .manual) {
        self.id = id
        self.at = at
        self.delta = delta
        self.kind = kind
    }

    enum CodingKeys: String, CodingKey { case id, at, delta, kind }

    /// `kind` is optional on disk; older files only had manual changes.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        at = try c.decode(Date.self, forKey: .at)
        delta = try c.decode(Double.self, forKey: .delta)
        kind = try c.decodeIfPresent(AdjustmentKind.self, forKey: .kind) ?? .manual
    }
}

/// A segment as listed in history, with the manual balance changes made during it.
public struct HistoryEntry: Equatable, Sendable, Identifiable {
    public struct Adjustment: Equatable, Sendable, Identifiable {
        public let adjustment: BalanceAdjustment
        /// Balance right after this change was made.
        public let balanceAfter: Double
        public var id: UUID { adjustment.id }
    }

    public let segment: HistorySegment
    /// The running segment, which ends at "now".
    public let isOpen: Bool
    /// Balance at the end of the segment, including its adjustments.
    public let balanceAfter: Double
    /// In time order.
    public let adjustments: [Adjustment]

    public var id: Date { segment.start }
}

/// What a history edit does to the other segments, for previews.
public struct HistoryChangeSummary: Equatable, Sendable {
    /// Activities whose segment disappears completely.
    public var replaced: [String] = []
    /// Activities whose segment loses part of its time.
    public var shortened: [String] = []
    /// Change in total None time (positive when a gap is left).
    public var noneDelta: TimeInterval = 0

    public init() {}

    /// Compares two timelines, ignoring the edited segment (identified by its old start)
    /// and None segments, which are reported through `noneDelta`.
    public static func compare(
        before: [HistorySegment], after: [HistorySegment], editedStart: Date
    ) -> HistoryChangeSummary {
        var summary = HistoryChangeSummary()
        func noneTime(_ segs: [HistorySegment]) -> TimeInterval {
            segs.filter { $0.activity.kind == .none }.reduce(0) { $0 + $1.duration }
        }
        summary.noneDelta = noneTime(after) - noneTime(before)
        for old in before where old.start != editedStart && old.activity.kind != .none {
            let kept = after
                .filter { $0.activity == old.activity }
                .reduce(0.0) { total, seg in
                    total + max(0, min(seg.end, old.end).timeIntervalSince(max(seg.start, old.start)))
                }
            if kept <= 0 {
                if !summary.replaced.contains(old.activity.name) { summary.replaced.append(old.activity.name) }
            } else if kept < old.duration - 0.5 {
                if !summary.shortened.contains(old.activity.name) { summary.shortened.append(old.activity.name) }
            }
        }
        return summary
    }
}
