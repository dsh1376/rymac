/// Level-of-detail index for one channel: level 0 is the raw values, level
/// k holds the min and max of each run of 2^k values. Drawing picks the
/// coarsest level that still has at least one bucket per pixel, so the cost
/// depends on the view width, not on the number of points.
///
/// NaN values (missing temperatures) are skipped; a bucket with only NaN
/// has NaN min and max.
public struct MinMaxPyramid: Sendable, Equatable {
    public private(set) var count = 0
    private var mins: [[Float]] = [[]]
    private var maxs: [[Float]] = [[]]

    public init() {}

    public init(_ values: some Sequence<Float>) {
        for v in values { append(v) }
    }

    public mutating func append(_ value: Float) {
        count += 1
        mins[0].append(value)
        maxs[0].append(value)
        var level = 0
        while mins[level].count % 2 == 0 {
            let n = mins[level].count
            let lo = Self.combineMin(mins[level][n - 2], mins[level][n - 1])
            let hi = Self.combineMax(maxs[level][n - 2], maxs[level][n - 1])
            if level + 1 == mins.count { mins.append([]); maxs.append([]) }
            mins[level + 1].append(lo)
            maxs[level + 1].append(hi)
            level += 1
        }
    }

    /// One bucket of the reduced series.
    public struct Bucket: Sendable, Equatable {
        /// Index of the first value in the bucket.
        public var start: Int
        public var min: Float
        public var max: Float

        public init(start: Int, min: Float, max: Float) {
            self.start = start; self.min = min; self.max = max
        }
    }

    /// Min/max buckets covering `range`, using at most about `2 * maxBuckets`
    /// buckets. The first bucket may start before `range` by less than one bucket
    /// width; the last ends at `range.upperBound`.
    public func buckets(in range: Range<Int>, maxBuckets: Int) -> [Bucket] {
        let range = range.clamped(to: 0..<count)
        guard !range.isEmpty, maxBuckets > 0 else { return [] }
        var level = 0
        while level + 1 < mins.count, range.count >> (level + 1) >= maxBuckets { level += 1 }
        let width = 1 << level
        let first = range.lowerBound / width
        let last = min(range.upperBound / width - 1, mins[level].count - 1)
        var out: [Bucket] = []
        out.reserveCapacity(last - first + 2)
        if first <= last {
            for b in first...last {
                out.append(Bucket(start: b * width, min: mins[level][b], max: maxs[level][b]))
            }
        }
        // Values after the last complete bucket at this level.
        let tail = (last + 1) * width
        if tail < range.upperBound {
            var lo = Float.nan, hi = Float.nan
            for i in tail..<range.upperBound {
                lo = Self.combineMin(lo, mins[0][i])
                hi = Self.combineMax(hi, maxs[0][i])
            }
            out.append(Bucket(start: tail, min: lo, max: hi))
        }
        return out
    }

    private static func combineMin(_ a: Float, _ b: Float) -> Float { a.isNaN ? b : b.isNaN ? a : Swift.min(a, b) }
    private static func combineMax(_ a: Float, _ b: Float) -> Float { a.isNaN ? b : b.isNaN ? a : Swift.max(a, b) }
}
