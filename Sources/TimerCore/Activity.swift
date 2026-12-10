import Foundation

public enum ActivityKind: String, Codable, Sendable {
    case countdown, none, task
}

public struct Activity: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public let name: String
    public let ratio: Double
    public let kind: ActivityKind

    public init(id: UUID, name: String, ratio: Double, kind: ActivityKind) {
        self.id = id
        self.name = name
        self.ratio = ratio
        self.kind = kind
    }

    /// Change in free-time balance per second while this activity is active.
    public var rate: Double {
        switch kind {
        case .countdown: return -1
        case .none: return 0
        case .task: return ratio
        }
    }

    public var isBuiltIn: Bool { Activity.isBuiltIn(id) }

    // MARK: Ratio limits

    /// Largest allowed absolute task ratio (free minutes earned per minute worked).
    public static let maxRatioMagnitude: Double = 1000

    public static func isValidRatio(_ ratio: Double) -> Bool {
        ratio.isFinite && abs(ratio) <= maxRatioMagnitude
    }

    // MARK: Built-in activities

    public static let countdownID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    public static let noneID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!

    public static let countdown = Activity(id: countdownID, name: "Free time", ratio: -1, kind: .countdown)
    public static let none = Activity(id: noneID, name: "None", ratio: 0, kind: .none)

    public static func isBuiltIn(_ id: UUID) -> Bool {
        id == countdownID || id == noneID
    }
}

public enum LedgerError: Error, Equatable {
    case emptyName, invalidRatio, invalidBalance, cannotDeleteBuiltIn, cannotEditBuiltIn
    case unknownActivity, invalidHistoryEdit
    case invalidAmount, notEnoughFreeTime, notEnoughBanked, bankAdjustmentLocked
}
