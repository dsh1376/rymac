import Foundation

/// Time strings used in files and the UI, same as the original host
/// (`app.exe` 0x14016c250): elapsed `HH:MM:SS.mmm`, wall clock
/// `YYYY-MM-DD HH:MM:SS.mmm`.
public enum TimeText {
    public static func elapsed(milliseconds ms: Int64) -> String {
        let ms = max(ms, 0)
        return String(format: "%02lld:%02lld:%02lld.%03lld",
                      ms / 3_600_000, ms % 3_600_000 / 60_000, ms % 60_000 / 1000, ms % 1000)
    }

    public static func wallClock(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .nanosecond], from: date)
        return String(format: "%04d-%02d-%02d %02d:%02d:%02d.%03d",
                      c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0, c.second ?? 0,
                      (c.nanosecond ?? 0) / 1_000_000)
    }

    public enum Parsed: Equatable, Sendable {
        case elapsed(milliseconds: Int64)
        case wallClock(Date)
    }

    /// Parses either form. A preceding sample resolves a clock time that repeats
    /// when daylight saving time ends.
    public static func parse(_ text: String, calendar: Calendar = .current, after previous: Date? = nil) -> Parsed? {
        let parts = text.split(separator: " ")
        switch parts.count {
        case 1:
            guard let ms = clockMilliseconds(parts[0]) else { return nil }
            return .elapsed(milliseconds: ms)
        case 2:
            let d = parts[0].split(separator: "-").compactMap { Int($0) }
            guard d.count == 3, let ms = clockMilliseconds(parts[1]),
                  (0..<86_400_000).contains(ms) else { return nil }
            let components = DateComponents(year: d[0], month: d[1], day: d[2],
                                            hour: Int(ms / 3_600_000), minute: Int(ms / 60_000 % 60),
                                            second: Int(ms / 1000 % 60))
            guard let first = calendar.date(from: components) else { return nil }
            let fraction = Double(ms % 1000) / 1000
            let date = first.addingTimeInterval(fraction)
            if let previous, date <= previous,
               let repeated = calendar.nextDate(after: first, matching: components,
                                                matchingPolicy: .strict, repeatedTimePolicy: .last) {
                let later = repeated.addingTimeInterval(fraction)
                if later > previous { return .wallClock(later) }
            }
            return .wallClock(date)
        default:
            return nil
        }
    }

    private static func clockMilliseconds(_ s: Substring) -> Int64? {
        let hms = s.split(separator: ":")
        // The bound keeps the sum below Int64.max (about 3.7e15 ms at most).
        let bound: ClosedRange<Int64> = -1_000_000_000...1_000_000_000
        guard hms.count == 3, let h = Int64(hms[0]), let m = Int64(hms[1]), bound.contains(h), bound.contains(m) else {
            return nil
        }
        let sec = hms[2].split(separator: ".")
        guard let first = sec.first, let whole = Int64(first), bound.contains(whole) else { return nil }
        var milli: Int64 = 0
        if sec.count == 2 {
            let digits = String(sec[1].prefix(3)).padding(toLength: 3, withPad: "0", startingAt: 0)
            guard let v = Int64(digits) else { return nil }
            milli = v
        }
        return ((h * 60 + m) * 60 + whole) * 1000 + milli
    }
}
