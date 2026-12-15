import Foundation
import RykenData

public struct Tick: Equatable, Sendable {
    public var value: Double
    public var label: String
}

public enum Ticks {
    /// A "nice" axis range containing `lo...hi`, with steps of 1, 2 or 5 × 10^n
    /// and about `target` ticks.
    public static func nice(lo: Double, hi: Double, target: Int = 5) -> (lo: Double, hi: Double, step: Double) {
        var lo = lo, hi = hi
        if !lo.isFinite || !hi.isFinite { return (0, 1, 0.2) }
        if hi - lo < 1e-9 {
            let pad = Swift.max(abs(lo) * 0.05, 0.001)
            lo -= pad; hi += pad
        }
        let raw = (hi - lo) / Double(Swift.max(target, 1))
        let magnitude = pow(10, floor(log10(raw)))
        let step = [1.0, 2, 5, 10].map { $0 * magnitude }.first { $0 >= raw } ?? 10 * magnitude
        return (floor(lo / step) * step, ceil(hi / step) * step, step)
    }

    /// Value ticks for a nice range, labelled with just enough decimals.
    public static func values(lo: Double, hi: Double, step: Double) -> [Tick] {
        guard step > 0, step.isFinite else { return [] }
        let decimals = Swift.max(0, Int(-floor(log10(step))))
        var out: [Tick] = []
        var v = lo
        while v <= hi + step * 1e-6 && out.count < 100 {
            let shown = abs(v) < step * 1e-6 ? 0 : v
            out.append(Tick(value: shown, label: String(format: "%.\(decimals)f", shown)))
            v += step
        }
        return out
    }

    /// Time steps a time axis may use, in ms.
    static let timeSteps: [Double] = [
        1, 2, 5, 10, 20, 50, 100, 200, 500,
        1_000, 2_000, 5_000, 10_000, 15_000, 30_000,
        60_000, 120_000, 300_000, 600_000, 900_000, 1_800_000,
        3_600_000, 7_200_000, 10_800_000, 21_600_000, 43_200_000, 86_400_000,
    ]

    /// Time ticks between `startMs` and `endMs` at least `minGapPx` apart.
    /// Labels are elapsed time, or wall-clock time when `startDate` is given.
    public static func time(startMs: Double, endMs: Double, width: Double, minGapPx: Double = 90,
                            startDate: Date? = nil) -> [Tick] {
        let span = endMs - startMs
        guard span > 0, width > 0 else { return [] }
        let minStep = span * minGapPx / width
        let step = timeSteps.first { $0 >= minStep } ?? (ceil(minStep / 86_400_000) * 86_400_000)
        var out: [Tick] = []
        var t = ceil(startMs / step) * step
        while t <= endMs && out.count < 200 {
            out.append(Tick(value: t, label: timeLabel(ms: t, step: step, startDate: startDate)))
            t += step
        }
        return out
    }

    static func timeLabel(ms: Double, step: Double, startDate: Date?) -> String {
        if let startDate {
            let f = DateFormatter()
            f.dateFormat = step < 1000 ? "HH:mm:ss.SSS" : "HH:mm:ss"
            return f.string(from: startDate.addingTimeInterval(ms / 1000))
        }
        let total = Int64(exactly: ms.rounded()) ?? (ms < 0 ? .min : .max)
        let h = total / 3_600_000, m = total / 60_000 % 60, s = total / 1000 % 60, milli = total % 1000
        if step < 1000 { return String(format: "%d:%02d.%03d", h * 60 + m, s, milli) }
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }
}
