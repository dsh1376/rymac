import Foundation
import RykenData

/// Statistics of a selected time range.
public struct RangeStats: Equatable, Sendable {
    public struct Values: Equatable, Sendable {
        public var min: Float
        public var max: Float
        public var mean: Float
    }

    public var startMs: Int64
    public var endMs: Int64
    public var pointCount: Int
    public var values: [Channel: Values]
    /// Charge and energy gained over the range (last minus first point).
    public var charge: Float
    public var energy: Float

    public var durationMs: Int64 { endMs - startMs }

    /// Stats over points `range` for `channels`. NaN values are skipped; a
    /// channel with no values is left out.
    public static func compute(_ data: ChartData, range: Range<Int>, channels: [Channel]) -> RangeStats? {
        let range = range.clamped(to: 0..<data.count)
        guard let first = range.first, let last = range.last else { return nil }
        var values: [Channel: Values] = [:]
        for c in channels {
            // Look up each stored column once. Temperature and energy share
            // still need ChartData's per-point conversion.
            let column = data.recording.columns[c]
            var lo = Float.infinity, hi = -Float.infinity, sum = 0.0, n = 0
            for i in range {
                let v = column?[i] ?? data.value(c, at: i)
                if v.isNaN { continue }
                lo = min(lo, v); hi = max(hi, v); sum += Double(v); n += 1
            }
            if n > 0 { values[c] = Values(min: lo, max: hi, mean: Float(sum / Double(n))) }
        }
        return RangeStats(startMs: data.timeMs(first), endMs: data.timeMs(last), pointCount: range.count, values: values,
                          charge: data.value(.charge, at: last) - data.value(.charge, at: first),
                          energy: data.value(.energy, at: last) - data.value(.energy, at: first))
    }
}
