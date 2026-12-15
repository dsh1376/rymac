import CoreGraphics
import Foundation
import RykenData

/// Channels plotted together in one horizontal lane, sharing a unit and a y axis.
public enum Lane: String, CaseIterable, Identifiable, Sendable {
    case voltage, current, power, dataLines, temperature, charge, energy, percent
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .voltage: String(localized: "电压", bundle: .module)
        case .current: String(localized: "电流", bundle: .module)
        case .power: String(localized: "功率", bundle: .module)
        case .dataLines: "D+/D−/CC"
        case .temperature: String(localized: "温度", bundle: .module)
        case .charge: String(localized: "电量", bundle: .module)
        case .energy: String(localized: "能量", bundle: .module)
        case .percent: String(localized: "百分比", bundle: .module)
        }
    }

    public var unit: String {
        switch self {
        case .voltage, .dataLines: "V"
        case .current: "A"
        case .power: "W"
        case .temperature: "°C"
        case .charge: "Ah"
        case .energy: "Wh"
        case .percent: "%"
        }
    }

    /// Smallest y range a lane shows. Keeps measurement noise around a flat
    /// signal (0.002 V on an idle port) from filling the lane.
    public var minimumSpan: Double {
        switch self {
        case .voltage, .dataLines: 1
        case .current: 0.1
        case .power: 0.5
        case .temperature: 5
        case .charge: 0.001
        case .energy: 0.005
        case .percent: 100
        }
    }

    public static func of(_ channel: Channel) -> Lane {
        switch channel {
        case .voltage: .voltage
        case .current: .current
        case .power: .power
        case .dPlus, .dMinus, .cc1, .cc2: .dataLines
        case .temperature: .temperature
        case .charge: .charge
        case .energy: .energy
        case .phoneBattery, .energyShare: .percent
        }
    }
}

extension Channel {
    /// Short name for legends and tooltips.
    public var label: String {
        switch self {
        case .voltage: String(localized: "电压", bundle: .module)
        case .current: String(localized: "电流", bundle: .module)
        case .power: String(localized: "功率", bundle: .module)
        case .dPlus: "D+"
        case .dMinus: "D−"
        case .cc1: "CC1"
        case .cc2: "CC2"
        case .temperature: String(localized: "温度", bundle: .module)
        case .phoneBattery: String(localized: "手机电量", bundle: .module)
        case .charge: String(localized: "电量", bundle: .module)
        case .energy: String(localized: "能量", bundle: .module)
        case .energyShare: String(localized: "能量占比", bundle: .module)
        }
    }

    public var unit: String { Lane.of(self).unit }

    /// Decimals shown for a value.
    public var decimals: Int {
        switch self {
        case .temperature: 0
        case .phoneBattery, .energyShare: 1
        case .charge, .energy: 4
        default: 3
        }
    }

    public func format(_ v: Float) -> String {
        v.isNaN ? "--" : String(format: "%.\(decimals)f %@", v, unit)
    }
}

/// Where each lane sits and how it maps values to y.
public struct LaneLayout: Equatable {
    public var lane: Lane
    public var channels: [Channel]
    public var frame: CGRect
    public var lo: Double
    public var hi: Double
    public var ticks: [Tick]

    public func y(_ value: Float) -> CGFloat {
        let t = (Double(value) - lo) / (hi - lo)
        return frame.maxY - CGFloat(t) * frame.height
    }
}

public enum LanePlanner {
    /// Splits `plot` into one lane per unit in channel order, with `gap`
    /// points between lanes, and fits each lane's y axis to the visible data.
    public static func layout(channels: [Channel], data: ChartData, visible: Range<Int>, plot: CGRect,
                              gap: CGFloat = 14, maxBuckets: Int,
                              marker: (channel: Channel, value: Float)? = nil) -> [LaneLayout] {
        var lanes: [Lane] = []
        var members: [Lane: [Channel]] = [:]
        for c in channels {
            let lane = Lane.of(c)
            if members[lane] == nil { lanes.append(lane) }
            members[lane, default: []].append(c)
        }
        guard !lanes.isEmpty else { return [] }
        let height = (plot.height - gap * CGFloat(lanes.count - 1)) / CGFloat(lanes.count)
        return lanes.enumerated().map { k, lane in
            let frame = CGRect(x: plot.minX, y: plot.minY + CGFloat(k) * (height + gap), width: plot.width, height: max(height, 1))
            var lo = Double.infinity, hi = -Double.infinity
            for c in members[lane]! {
                for b in data.buckets(c, in: visible, maxBuckets: maxBuckets) where !b.min.isNaN {
                    lo = min(lo, Double(b.min)); hi = max(hi, Double(b.max))
                }
            }
            if let marker, members[lane]!.contains(marker.channel) {
                lo = min(lo, Double(marker.value))
                hi = max(hi, Double(marker.value))
            }
            if lo > hi { lo = 0; hi = lane.minimumSpan }
            if lane == .percent { lo = min(lo, 0); hi = max(hi, 100) }
            if hi - lo < lane.minimumSpan {
                let mid = (lo + hi) / 2
                let dataLo = lo
                lo = mid - lane.minimumSpan / 2; hi = mid + lane.minimumSpan / 2
                // Readings that never go negative get no negative axis.
                if dataLo >= 0, lo < 0 { hi -= lo; lo = 0 }
            }
            let target = max(2, min(5, Int(height / 44)))
            let nice = Ticks.nice(lo: lo, hi: hi, target: target)
            return LaneLayout(lane: lane, channels: members[lane]!, frame: frame, lo: nice.lo, hi: nice.hi,
                              ticks: Ticks.values(lo: nice.lo, hi: nice.hi, step: nice.step))
        }
    }
}

public enum Polyline {
    /// Points to stroke for one channel. A bucket of one value is one point; a
    /// wider bucket is a vertical min-max segment, so spikes stay visible at
    /// any zoom. NaN buckets split the line (empty array marks a break).
    public static func segments(_ channel: Channel, data: ChartData, visible: Range<Int>, viewport: Viewport,
                                lane: LaneLayout, maxBuckets: Int) -> [[CGPoint]] {
        let buckets = data.buckets(channel, in: visible, maxBuckets: maxBuckets)
        var out: [[CGPoint]] = []
        var current: [CGPoint] = []
        current.reserveCapacity(buckets.count * 2)
        let width = Double(lane.frame.width)
        for b in buckets {
            if b.min.isNaN {
                if !current.isEmpty { out.append(current); current = [] }
                continue
            }
            let x = lane.frame.minX + CGFloat(viewport.x(forMs: Double(data.timeMs(b.start)), width: width))
            if b.min == b.max {
                current.append(CGPoint(x: x, y: lane.y(b.min)))
            } else {
                // Enter at the end nearer the previous point, to avoid zigzags.
                let previousY = current.last?.y
                let yMin = lane.y(b.min), yMax = lane.y(b.max)
                if let p = previousY, abs(p - yMax) < abs(p - yMin) {
                    current.append(CGPoint(x: x, y: yMax)); current.append(CGPoint(x: x, y: yMin))
                } else {
                    current.append(CGPoint(x: x, y: yMin)); current.append(CGPoint(x: x, y: yMax))
                }
            }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }
}
