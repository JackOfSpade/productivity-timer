import Foundation

public enum TimeFormat {
    /// Formats seconds as `[-]H:MM:SS`, or `[-]MM:SS` under an hour. Fractions are
    /// truncated toward zero so a countdown shows a whole second until it elapses.
    public static func format(_ seconds: Double) -> String {
        let t = seconds.rounded(.towardZero)
        guard t.isFinite, abs(t) < 9e15 else { return "--:--" }
        let total = Int64(t)
        let mag = total.magnitude
        let h = mag / 3600
        let m = (mag % 3600) / 60
        let s = mag % 60
        let sign = total < 0 ? "-" : ""
        let mmss = "\(twoDigits(m)):\(twoDigits(s))"
        return h > 0 ? "\(sign)\(h):\(mmss)" : "\(sign)\(mmss)"
    }

    private static func twoDigits(_ v: UInt64) -> String {
        v < 10 ? "0\(v)" : "\(v)"
    }

    /// Parses `H:MM:SS`, `M:SS`, or a plain number of minutes, with optional sign.
    public static func parse(_ text: String) -> Double? {
        var s = Substring(text.trimmingCharacters(in: .whitespacesAndNewlines))
        let negative = s.first == "-"
        if s.first == "-" || s.first == "+" { s.removeFirst() }

        let parts = s.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        var values: [Double] = []
        values.reserveCapacity(parts.count)
        for p in parts {
            guard !p.isEmpty, p.allSatisfy(\.isASCIIDigit), let v = Double(p) else { return nil }
            values.append(v)
        }
        // Only the leading component may be 60 or more.
        guard values.dropFirst().allSatisfy({ $0 < 60 }) else { return nil }

        let total: Double
        switch values.count {
        case 1: total = values[0] * 60
        case 2: total = values[0] * 60 + values[1]
        default: total = values[0] * 3600 + values[1] * 60 + values[2]
        }
        guard total.isFinite else { return nil }
        if total == 0 { return 0 }
        return negative ? -total : total
    }
}

public enum RatioFormat {
    private static let style = FloatingPointFormatStyle<Double>(locale: Locale(identifier: "en_US_POSIX"))
        .precision(.fractionLength(0...4))
        .grouping(.never)

    /// Just the number, without the "1 : " prefix ("?" when not finite).
    public static func formatValue(_ r: Double) -> String {
        guard r.isFinite else { return "?" }
        var str = r.formatted(style)
        if str == "-0" { str = "0" }
        return str
    }

    public static func format(_ r: Double) -> String {
        "1 : \(formatValue(r))"
    }

    /// Accepts a plain decimal (`[+|-]digits[.digits]`) within the allowed ratio range,
    /// optionally preceded by the display prefix `1 :` (any whitespace around the colon).
    /// Rejects forms `Double.init` would otherwise accept, such as hex, exponents, or "inf".
    public static func parse(_ text: String) -> Double? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.first == "1" {
            let rest = s.dropFirst().drop(while: { $0.isWhitespace })
            if rest.first == ":" {
                s = String(rest.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        var body = Substring(s)
        if body.first == "-" || body.first == "+" { body.removeFirst() }
        let pieces = body.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(pieces.count),
              pieces.allSatisfy({ $0.allSatisfy(\.isASCIIDigit) }),
              pieces.contains(where: { !$0.isEmpty }),
              let v = Double(s), Activity.isValidRatio(v)
        else { return nil }
        return v
    }
}

private extension Character {
    var isASCIIDigit: Bool { ("0"..."9").contains(self) }
}

/// Wall-clock times typed into the history editor.
public enum ClockTimeFormat {
    /// Parses a time ("2:36 PM", "2:36p", "1436", "14:36", "2 pm"), optionally after a
    /// date ("Dec 10, 2:36 PM", "12/10 14:36"). Missing parts come from `base`.
    public static func parse(_ raw: String, on base: Date, withDate: Bool) -> Date? {
        let cal = Calendar.current
        let cleaned = raw.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "\u{202F}", with: " ")  // narrow no-break space in "2:36 PM"
            .lowercased()
        guard let match = cleaned.firstMatch(
            of: /(\d{1,2})(?::?(\d{2}))?\s*(am|pm|a|p)?$/)
        else { return nil }
        guard var hour = Int(match.1) else { return nil }
        let minute = match.2.flatMap { Int($0) } ?? 0
        if let suffix = match.3 {
            guard (1...12).contains(hour) else { return nil }
            if suffix.hasPrefix("p"), hour != 12 { hour += 12 }
            if suffix.hasPrefix("a"), hour == 12 { hour = 0 }
        }
        guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }

        var day = cal.dateComponents([.year, .month, .day], from: base)
        let datePart = cleaned[..<match.range.lowerBound]
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
            .replacingOccurrences(of: " at", with: "", options: .anchored.union(.backwards))
        if !datePart.isEmpty {
            guard withDate, let parsed = parseDay(String(datePart), year: day.year ?? 2000)
            else { return nil }
            day = parsed
        }
        day.hour = hour
        day.minute = minute
        return cal.date(from: day)
    }

    private static func parseDay(_ text: String, year: Int) -> DateComponents? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.defaultDate = Calendar.current.date(from: DateComponents(year: year))
        for format in ["MMM d", "MMMM d", "M/d", "MMM d yyyy", "M/d/yyyy"] {
            f.dateFormat = format
            if let d = f.date(from: text) {
                return Calendar.current.dateComponents([.year, .month, .day], from: d)
            }
        }
        return nil
    }
}
