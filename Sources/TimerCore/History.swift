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

/// A manual balance change ("set balance"), stored as a delta so that editing earlier
/// history still shifts the current balance.
public struct BalanceAdjustment: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public var at: Date
    public var delta: Double

    public init(id: UUID = UUID(), at: Date, delta: Double) {
        self.id = id
        self.at = at
        self.delta = delta
    }
}

/// One line of the history list, with the balance after it.
public enum HistoryRow: Equatable, Sendable, Identifiable {
    /// `isOpen` marks the running segment, which ends at "now".
    case segment(HistorySegment, isOpen: Bool, balanceAfter: Double)
    case adjustment(BalanceAdjustment, balanceAfter: Double)

    public var id: String {
        switch self {
        case .segment(let s, _, _): return "s\(s.start.timeIntervalSince1970)"
        case .adjustment(let a, _): return "a\(a.id)"
        }
    }

    public var balanceAfter: Double {
        switch self {
        case .segment(_, _, let b), .adjustment(_, let b): return b
        }
    }
}
