import Foundation

/// The hourly wage used to value banked free time. It is set by hand (see
/// `WageRate.current`); the app asks for a review once `nextChange` has passed.
public struct WageRate: Equatable, Sendable {
    /// US dollars per hour.
    public let hourly: Double
    /// Day the figure was checked.
    public let asOf: Date
    /// Next date the figure is known to change. Review is due `reviewBuffer` after it.
    public let nextChange: Date
    public let source: String

    /// Lets the published data catch up with the change before asking for a review.
    public static let reviewBuffer: TimeInterval = 14 * 24 * 3600

    public init(hourly: Double, asOf: Date, nextChange: Date, source: String) {
        self.hourly = hourly
        self.asOf = asOf
        self.nextChange = nextChange
        self.source = source
    }

    public var reviewDue: Date { nextChange.addingTimeInterval(Self.reviewBuffer) }

    public func needsReview(at now: Date) -> Bool { now >= reviewDue }

    public func dollars(forSeconds seconds: Double) -> Double { seconds / 3600 * hourly }

    public func seconds(forDollars dollars: Double) -> Double { dollars / hourly * 3600 }

    /// To update: average `max(state minimum, 7.25)` over the 50 states + DC on the
    /// day of the update (federal $7.25 floor), and set `nextChange` to the next date
    /// any state's minimum changes (usually Jan 1).
    ///
    /// 2026-12-10: $11.53. Sources agreed: FedRateCalc state-minimum-wage-2026-2027
    /// (data as of 2026-10-16) and DOL consolidated table (updated 2026-11-05).
    /// Next: 16 states rise on 2027-01-01 (about $11.71 with announced rates).
    public static let current = WageRate(
        hourly: 11.53,
        asOf: day(2026, 12, 10),
        nextChange: day(2027, 1, 1),
        source: "Average state minimum wage (50 states + DC, $7.25 federal floor)")

    static func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        var c = DateComponents()
        c.year = y
        c.month = m
        c.day = d
        return Calendar(identifier: .gregorian).date(from: c)!
    }
}
