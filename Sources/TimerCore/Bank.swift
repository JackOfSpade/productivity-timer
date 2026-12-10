import Foundation

/// One movement in the bank. The bank holds time; dollars are that time valued at a
/// wage, so the banked dollar amount follows the wage while the time stays put.
public struct BankTransaction: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        /// Free time moved into the bank.
        case deposit
        /// Banked money spent; the time is gone.
        case spend
        /// Banked time moved back into free time.
        case withdrawal
    }

    public let id: UUID
    public let at: Date
    public let kind: Kind
    /// Banked time moved, always positive.
    public let seconds: Double
    /// Dollars per hour when this happened, so the entry keeps its dollar value.
    public let hourlyRate: Double
    /// What was bought (spends only).
    public let note: String

    public init(
        id: UUID = UUID(), at: Date, kind: Kind, seconds: Double, hourlyRate: Double,
        note: String = ""
    ) {
        self.id = id
        self.at = at
        self.kind = kind
        self.seconds = seconds
        self.hourlyRate = hourlyRate
        self.note = note
    }

    /// Dollar value when this happened.
    public var dollars: Double { seconds / 3600 * hourlyRate }

    /// Change in banked time.
    public var signedSeconds: Double { kind == .deposit ? seconds : -seconds }

    var isValid: Bool {
        seconds.isFinite && seconds > 0 && hourlyRate.isFinite && hourlyRate > 0
    }
}

extension LedgerState {
    /// Leftover a request may exceed the available amount by and still take all of it:
    /// the free-time "All" races the ticking clock, and dollar amounts are rounded to cents.
    static let bankTimeSlack: TimeInterval = 1
    static let bankDollarSlack: Double = 0.005

    /// Time held in the bank.
    public var bankedSeconds: Double {
        max(0, bankLog.reduce(0) { $0 + $1.signedSeconds })
    }

    public func bankedDollars(at rate: WageRate) -> Double {
        rate.dollars(forSeconds: bankedSeconds)
    }

    /// Moves free time into the bank. At most the current positive balance.
    @discardableResult
    public mutating func bankTime(
        _ seconds: Double, rate: WageRate, at now: Date
    ) throws -> BankTransaction {
        guard seconds.isFinite, seconds > 0, rate.hourly > 0 else {
            throw LedgerError.invalidAmount
        }
        let available = balance(at: now)
        var amount = seconds
        if amount > available {
            guard available > 0, amount - available <= Self.bankTimeSlack else {
                throw LedgerError.notEnoughFreeTime
            }
            amount = available
        }
        let entry = BankTransaction(
            at: max(anchor, now), kind: .deposit, seconds: amount, hourlyRate: rate.hourly)
        addTransfer(entry, delta: -amount, kind: .bankDeposit, at: now)
        return entry
    }

    /// Moves banked money back into free time at today's rate.
    @discardableResult
    public mutating func withdraw(
        dollars: Double, rate: WageRate, at now: Date
    ) throws -> BankTransaction {
        let seconds = try bankSeconds(for: dollars, rate: rate)
        let entry = BankTransaction(
            at: max(anchor, now), kind: .withdrawal, seconds: seconds, hourlyRate: rate.hourly)
        addTransfer(entry, delta: seconds, kind: .bankWithdrawal, at: now)
        return entry
    }

    /// Spends banked money. Free time is not touched.
    @discardableResult
    public mutating func spend(
        dollars: Double, note: String, rate: WageRate, at now: Date
    ) throws -> BankTransaction {
        let seconds = try bankSeconds(for: dollars, rate: rate)
        let entry = BankTransaction(
            at: max(anchor, now), kind: .spend, seconds: seconds, hourlyRate: rate.hourly,
            note: note.trimmingCharacters(in: .whitespacesAndNewlines))
        bankLog.append(entry)
        return entry
    }

    /// Banked time worth `dollars`, or all of it when `dollars` is within a rounding
    /// error of the whole bank.
    private func bankSeconds(for dollars: Double, rate: WageRate) throws -> Double {
        guard dollars.isFinite, dollars > 0, rate.hourly > 0 else {
            throw LedgerError.invalidAmount
        }
        let held = bankedSeconds
        let heldDollars = rate.dollars(forSeconds: held)
        // Within half a cent of the whole bank (either side) counts as all of it, so
        // spending the amount shown leaves no invisible dust.
        if dollars >= heldDollars - Self.bankDollarSlack {
            guard held > 0, dollars - heldDollars <= Self.bankDollarSlack else {
                throw LedgerError.notEnoughBanked
            }
            return held
        }
        return min(held, rate.seconds(forDollars: dollars))
    }

    private mutating func addTransfer(
        _ entry: BankTransaction, delta: Double, kind: AdjustmentKind, at now: Date
    ) {
        settle(at: now)
        adjustments.append(BalanceAdjustment(at: max(anchor, now), delta: delta, kind: kind))
        bankLog.append(entry)
        // A point event, like "set balance": keep the running activity one segment.
        normalizeHistory()
    }
}

public enum MoneyFormat {
    private static let style = FloatingPointFormatStyle<Double>.Currency(
        code: "USD", locale: Locale(identifier: "en_US"))

    /// "$1,234.56".
    public static func format(_ dollars: Double) -> String {
        guard dollars.isFinite else { return "$?" }
        let rounded = (dollars * 100).rounded() / 100
        return (rounded == 0 ? 0 : rounded).formatted(style)
    }

    /// Accepts "12", "12.5", "$1,234.56" (at most two decimals, not negative).
    public static func parse(_ text: String) -> Double? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.first == "$" { s.removeFirst() }
        s = s.replacingOccurrences(of: ",", with: "")
        let pieces = s.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(pieces.count),
            pieces.allSatisfy({ $0.allSatisfy { ("0"..."9").contains($0) } }),
            pieces.contains(where: { !$0.isEmpty }),
            pieces.count == 1 || pieces[1].count <= 2,
            let v = Double(s), v.isFinite
        else { return nil }
        return v
    }
}
