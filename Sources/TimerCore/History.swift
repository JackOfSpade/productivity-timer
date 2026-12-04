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
