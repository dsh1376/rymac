import Foundation

/// Plot and file channels. Raw values are the field names of the original
/// `RegularData` record.
public enum Channel: String, CaseIterable, Sendable, Codable {
    case voltage, current, power
    case dPlus = "d_plus", dMinus = "d_minus", cc1, cc2
    case temperature
    case phoneBattery = "phone_power"
    case charge, energy
    /// Share of the recording's energy reached at each point, in percent.
    case energyShare = "ed"
}

/// One recorded point.
public struct Point: Sendable, Equatable {
    /// Milliseconds since the start of the recording.
    public var timeMs: Int64
    public var voltage: Float = 0
    public var current: Float = 0
    public var power: Float = 0
    public var dPlus: Float = 0
    public var dMinus: Float = 0
    public var cc1: Float = 0
    public var cc2: Float = 0
    public var temperature: UInt16?
    public var phoneBattery: Float = 0
    /// Ah since the start of the recording.
    public var charge: Float = 0
    /// Wh since the start of the recording.
    public var energy: Float = 0

    public init(timeMs: Int64) { self.timeMs = timeMs }
}

/// How point times are shown and stored in files.
public enum TimeStyle: Sendable, Equatable {
    case elapsed
    /// Wall-clock times; requires `Recording.startDate`.
    case wallClock
}

/// A recording in column form, so channels can be plotted and reduced
/// without copying.
public struct Recording: Sendable {
    public var title: String
    /// Recording interval the user chose, in milliseconds.
    public var intervalMs: Int
    /// Wall-clock time of `timeMs == 0`, when known.
    public var startDate: Date?
    public var timeStyle: TimeStyle
    /// Device frames read while recording (the file's `stats.total_read`).
    public var framesRead: Int64
    /// Duration of the recording in milliseconds (the file's `stats.elapsed_time`).
    public var elapsedMs: Int64

    public private(set) var time: [Int64] = []
    public private(set) var columns: [Channel: [Float]] = [:]
    /// Raw temperatures; `noTemperature` marks a missing reading.
    public private(set) var temperatureRaw: [UInt16] = []

    public static let noTemperature: UInt16 = .max
    static let storedChannels: [Channel] = [.voltage, .current, .power, .dPlus, .dMinus, .cc1, .cc2,
                                            .phoneBattery, .charge, .energy]

    public init(title: String = "Real-time Test Chart", intervalMs: Int = 200, startDate: Date? = nil,
                timeStyle: TimeStyle = .elapsed) {
        self.title = title
        self.intervalMs = intervalMs
        self.startDate = startDate
        self.timeStyle = timeStyle
        self.framesRead = 0
        self.elapsedMs = 0
        for c in Self.storedChannels { columns[c] = [] }
    }

    public var count: Int { time.count }
    public var isEmpty: Bool { time.isEmpty }

    public mutating func reserveCapacity(_ n: Int) {
        time.reserveCapacity(n)
        temperatureRaw.reserveCapacity(n)
        for c in Self.storedChannels { columns[c]!.reserveCapacity(n) }
    }

    public mutating func append(_ p: Point) {
        time.append(p.timeMs)
        columns[.voltage]!.append(p.voltage)
        columns[.current]!.append(p.current)
        columns[.power]!.append(p.power)
        columns[.dPlus]!.append(p.dPlus)
        columns[.dMinus]!.append(p.dMinus)
        columns[.cc1]!.append(p.cc1)
        columns[.cc2]!.append(p.cc2)
        columns[.phoneBattery]!.append(p.phoneBattery)
        columns[.charge]!.append(p.charge)
        columns[.energy]!.append(p.energy)
        temperatureRaw.append(p.temperature ?? Self.noTemperature)
    }

    public subscript(i: Int) -> Point {
        var p = Point(timeMs: time[i])
        p.voltage = columns[.voltage]![i]
        p.current = columns[.current]![i]
        p.power = columns[.power]![i]
        p.dPlus = columns[.dPlus]![i]
        p.dMinus = columns[.dMinus]![i]
        p.cc1 = columns[.cc1]![i]
        p.cc2 = columns[.cc2]![i]
        p.phoneBattery = columns[.phoneBattery]![i]
        p.charge = columns[.charge]![i]
        p.energy = columns[.energy]![i]
        let t = temperatureRaw[i]
        p.temperature = t == Self.noTemperature ? nil : t
        return p
    }

    /// Values of one channel. Missing temperatures are NaN.
    public func values(_ channel: Channel) -> [Float] {
        switch channel {
        case .temperature: temperatureRaw.map { $0 == Self.noTemperature ? .nan : Float($0) }
        case .energyShare: energyShare(columns[.energy]!)
        default: columns[channel]!
        }
    }

    /// Text of point `i`'s time in the recording's time style.
    public func timeText(at i: Int, calendar: Calendar = .current) -> String {
        if timeStyle == .wallClock, let startDate {
            return TimeText.wallClock(startDate.addingTimeInterval(Double(time[i]) / 1000), calendar: calendar)
        }
        return TimeText.elapsed(milliseconds: time[i])
    }

    /// Merges each pair of neighbouring points into one, halving the point
    /// count while keeping the whole time span. Averages measured values;
    /// takes counters and the temperature from the later point.
    public mutating func halveResolution() {
        guard count >= 2 else { return }
        let doubled = intervalMs.multipliedReportingOverflow(by: 2)
        var merged = Recording(title: title, intervalMs: doubled.overflow ? .max : doubled.partialValue,
                               startDate: startDate, timeStyle: timeStyle)
        merged.framesRead = framesRead
        merged.elapsedMs = elapsedMs
        merged.reserveCapacity(count / 2 + 1)
        var i = 0
        while i + 1 < count {
            let a = self[i], b = self[i + 1]
            var p = b
            p.timeMs = a.timeMs
            p.voltage = (a.voltage + b.voltage) / 2
            p.current = (a.current + b.current) / 2
            p.power = (a.power + b.power) / 2
            p.dPlus = (a.dPlus + b.dPlus) / 2
            p.dMinus = (a.dMinus + b.dMinus) / 2
            p.cc1 = (a.cc1 + b.cc1) / 2
            p.cc2 = (a.cc2 + b.cc2) / 2
            p.phoneBattery = (a.phoneBattery + b.phoneBattery) / 2
            merged.append(p)
            i += 2
        }
        if i < count { merged.append(self[i]) }
        self = merged
    }

    /// Approximate memory use of the point data.
    public var byteCount: Int { count * byteCountPerPoint }
    public var byteCountPerPoint: Int { 8 + 2 + 4 * Self.storedChannels.count }
}

/// Estimated battery capacity in mAh from measured USB energy and conversion efficiency.
public func estimatedMilliampHours(energyWh: Double, batteryVoltage: Double, efficiencyPercent: Double) -> Double? {
    guard energyWh.isFinite, energyWh >= 0, batteryVoltage.isFinite, batteryVoltage > 0,
          efficiencyPercent > 0, efficiencyPercent <= 100 else { return nil }
    let capacity = energyWh / batteryVoltage * (efficiencyPercent / 100) * 1000
    return capacity.isFinite ? capacity : nil
}

/// Energy share in percent with one decimal: `(e - e0) / (eN - e0) * 100`.
/// Same rules as the original (`sample.rs::energy_distribution`): all zero
/// when the range is not positive, zero for points below the first energy.
public func energyShare(_ energy: [Float]) -> [Float] {
    guard let first = energy.first, let last = energy.last else { return [] }
    let range = last - first
    guard range > 0 else { return Array(repeating: 0, count: energy.count) }
    return energy.map { e in
        let delta = e - first
        return delta > 0 ? (delta * 100 / range * 10).rounded() / 10 : 0
    }
}
