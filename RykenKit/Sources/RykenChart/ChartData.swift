import Foundation
import RykenData

/// Read-only view of a recording and its LOD pyramids for one drawing pass.
///
/// Build it inside `CaptureEngine.withLiveTrace` for live data, or once for a
/// document. It does not copy point data.
public struct ChartData: Sendable {
    public let recording: Recording
    public let pyramids: [Channel: MinMaxPyramid]

    public init(recording: Recording, pyramids: [Channel: MinMaxPyramid]) {
        self.recording = recording
        self.pyramids = pyramids
    }

    /// Builds the pyramids for a finished recording (documents).
    public static func pyramids(for recording: Recording) -> [Channel: MinMaxPyramid] {
        Dictionary(uniqueKeysWithValues: Channel.allCases.filter { $0 != .energyShare }
            .map { ($0, MinMaxPyramid(recording.values($0))) })
    }

    public var count: Int { recording.count }
    public var isEmpty: Bool { recording.isEmpty }
    public func timeMs(_ i: Int) -> Int64 { recording.time[i] }
    /// Time of the last point, or 0.
    public var endMs: Int64 { recording.time.last ?? 0 }

    /// Value of `channel` at point `i`. Temperature is NaN when missing.
    public func value(_ channel: Channel, at i: Int) -> Float {
        switch channel {
        case .temperature:
            let t = recording.temperatureRaw[i]
            return t == Recording.noTemperature ? .nan : Float(t)
        case .energyShare:
            return share(recording.columns[.energy]![i], rounded: true)
        default:
            return recording.columns[channel]![i]
        }
    }

    /// Min/max buckets of `channel` over `range` for about `maxBuckets` pixels.
    public func buckets(_ channel: Channel, in range: Range<Int>, maxBuckets: Int) -> [MinMaxPyramid.Bucket] {
        if channel == .energyShare {
            // Energy only grows, so the share of a bucket's min and max is the
            // share bucket. Unrounded: drawing does not need the original's 0.1 % steps.
            return (pyramids[.energy]?.buckets(in: range, maxBuckets: maxBuckets) ?? []).map {
                .init(start: $0.start, min: share($0.min, rounded: false), max: share($0.max, rounded: false))
            }
        }
        return pyramids[channel]?.buckets(in: range, maxBuckets: maxBuckets) ?? []
    }

    /// `energyShare` for one energy value, against the whole recording.
    func share(_ e: Float, rounded: Bool) -> Float {
        guard let energy = recording.columns[.energy], let first = energy.first, let last = energy.last else { return 0 }
        let range = last - first
        let delta = e - first
        guard range > 0, delta > 0 else { return 0 }
        let v = delta * 100 / range
        return rounded ? (v * 10).rounded() / 10 : v
    }

    /// Index of the first point at or after `ms`.
    public func index(atOrAfter ms: Double) -> Int {
        var lo = 0, hi = count
        while lo < hi {
            let mid = (lo + hi) / 2
            if Double(recording.time[mid]) < ms { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// Points whose time falls in `[startMs, endMs]`, widened by one point on
    /// each side so lines reach the plot edges.
    public func indexRange(startMs: Double, endMs: Double) -> Range<Int> {
        guard count > 0 else { return 0..<0 }
        let lo = max(index(atOrAfter: startMs) - 1, 0)
        let hi = min(index(atOrAfter: endMs) + 1, count)
        return lo..<max(lo, hi)
    }

    /// Index of the point nearest to `ms`.
    public func nearestIndex(to ms: Double) -> Int? {
        guard count > 0 else { return nil }
        let i = index(atOrAfter: ms)
        if i == 0 { return 0 }
        if i == count { return count - 1 }
        return ms - Double(recording.time[i - 1]) <= Double(recording.time[i]) - ms ? i - 1 : i
    }
}

/// One append-only recording. Index only the channels in the current plot.
/// Retain the index across draws without retaining the recorder's column buffers.
public final class RecordingIndex {
    private var intervalMs: Int?
    private var pyramids: [Channel: MinMaxPyramid] = [:]

    public init() {}

    public func data(for recording: Recording, channels: [Channel]) -> ChartData {
        if intervalMs != recording.intervalMs {
            pyramids.removeAll()
            intervalMs = recording.intervalMs
        }
        let required = Set(channels.map { $0 == .energyShare ? Channel.energy : $0 })
        for key in pyramids.keys where !required.contains(key) { pyramids[key] = nil }
        for channel in required {
            if pyramids[channel] == nil || pyramids[channel]!.count > recording.count {
                pyramids[channel] = MinMaxPyramid(recording.values(channel))
                continue
            }
            let start = pyramids[channel]!.count
            guard start < recording.count else { continue }
            if channel == .temperature {
                for raw in recording.temperatureRaw[start...] {
                    pyramids[channel]!.append(raw == Recording.noTemperature ? .nan : Float(raw))
                }
            } else {
                for value in recording.columns[channel]![start...] { pyramids[channel]!.append(value) }
            }
        }
        return ChartData(recording: recording, pyramids: pyramids)
    }
}
