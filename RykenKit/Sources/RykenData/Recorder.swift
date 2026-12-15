import Foundation
import RykenProtocol

/// Condition that ends a recording automatically.
public struct AutoStop: Sendable, Equatable {
    public enum Quantity: String, Sendable, CaseIterable { case power, current }
    public var quantity: Quantity
    /// Stop when the quantity is at or below this value (W or A).
    public var threshold: Float
    /// ...for at least this many seconds (minimum 1, as in the original).
    public var seconds: Int

    public init(quantity: Quantity, threshold: Float, seconds: Int) {
        self.quantity = quantity
        self.threshold = threshold
        self.seconds = seconds
    }
}

/// Turns the tester's frame stream into a `Recording`.
///
/// - Points: frames are grouped in fixed time bins of `intervalMs`; each bin
///   becomes one point holding the mean of its frames (temperature and phone
///   battery from the last frame). Empty bins produce no point.
/// - Charge and energy integrate every frame, not only recorded points.
/// - When the recording exceeds `byteLimit`, it halves its resolution and the
///   bin width doubles, so the whole time span stays.
public struct Recorder: Sendable {
    public private(set) var recording: Recording
    public var autoStop: AutoStop?
    public var byteLimit: Int
    /// Set once the auto-stop condition held long enough.
    public private(set) var stopped = false

    private var binMs: Int64
    private var binOriginMs: Int64 = 0
    private var binStart: Int64?
    private var acc = Accumulator()
    private var lastFrameMs: Int64?
    /// Ah and Wh through the latest frame, including the open bin.
    package private(set) var charge: Double = 0
    package private(set) var energy: Double = 0
    package private(set) var integratedMs: Int64 = 0
    package private(set) var voltHours: Double = 0
    private var conditionSinceMs: Int64?

    /// Largest gap between frames that counts toward charge and energy.
    static let maxIntegrationGapMs: Int64 = 2000

    public init(intervalMs: Int, title: String = "Real-time Test Chart", startDate: Date = Date(),
                timeStyle: TimeStyle = .elapsed, byteLimit: Int = 100 << 20) {
        precondition(intervalMs > 0, "interval must be positive: \(intervalMs)")
        self.recording = Recording(title: title, intervalMs: intervalMs, startDate: startDate, timeStyle: timeStyle)
        self.binMs = Int64(intervalMs)
        self.byteLimit = byteLimit
    }

    /// Adds one frame received `ms` milliseconds after the recording started.
    /// Returns true when a new point was appended.
    @discardableResult
    public mutating func add(_ m: Reading, atMs ms: Int64) -> Bool {
        guard !stopped else { return false }
        recording.framesRead += 1
        recording.elapsedMs = ms
        if let last = lastFrameMs {
            let gap = ms - last
            if gap > Self.maxIntegrationGapMs { resetAutoStopTimer() }
            let duration = min(gap, Self.maxIntegrationGapMs)
            integratedMs += duration
            let hours = Double(duration) / 3_600_000
            voltHours += Double(m.voltage) * hours
            charge += Double(m.current) * hours
            energy += Double(m.power) * hours
        }
        lastFrameMs = ms
        checkAutoStop(m, ms: ms)

        var appended = false
        let bin = binOriginMs + (ms - binOriginMs) / binMs * binMs
        if let start = binStart, bin != start {
            let previousWidth = binMs
            appended = flush(binStartMs: start)
            // Start the wider bins at the boundary after the last flushed bin.
            // Aligning to zero could put this frame back in a committed bin.
            if binMs != previousWidth { binOriginMs = bin }
        }
        binStart = bin
        acc.add(m, charge: charge, energy: energy)
        if stopped, let start = binStart { appended = flush(binStartMs: start) || appended }
        return appended
    }

    /// Writes out the partly filled last bin. Call when recording ends.
    public mutating func finish() {
        if let start = binStart { _ = flush(binStartMs: start) }
    }

    private mutating func flush(binStartMs: Int64) -> Bool {
        guard let p = acc.point(at: binStartMs) else { return false }
        recording.append(p)
        acc = Accumulator()
        binStart = nil
        if recording.byteCount > byteLimit {
            recording.halveResolution()
            let doubled = binMs.multipliedReportingOverflow(by: 2)
            binMs = doubled.overflow ? .max : doubled.partialValue
        }
        return true
    }

    /// A sampling interruption breaks the run of consecutive low readings.
    package mutating func resetAutoStopTimer() {
        conditionSinceMs = nil
    }

    private mutating func checkAutoStop(_ m: Reading, ms: Int64) {
        guard let rule = autoStop else { return }
        let value = rule.quantity == .power ? m.power : m.current
        guard value <= rule.threshold else { resetAutoStopTimer(); return }
        let since = conditionSinceMs ?? ms
        conditionSinceMs = since
        if ms - since >= Int64(max(rule.seconds, 1)) * 1000 { stopped = true }
    }
}

private struct Accumulator {
    var n = 0
    var sums = [Double](repeating: 0, count: 7)
    var last: Reading?
    var charge: Double = 0
    var energy: Double = 0

    mutating func add(_ m: Reading, charge: Double, energy: Double) {
        n += 1
        let v = [m.voltage, m.current, m.power, m.dPlus, m.dMinus, m.cc1, m.cc2]
        for i in 0..<7 { sums[i] += Double(v[i]) }
        last = m
        self.charge = charge
        self.energy = energy
    }

    func point(at ms: Int64) -> Point? {
        guard n > 0, let last else { return nil }
        let mean = sums.map { Float($0 / Double(n)) }
        var p = Point(timeMs: ms)
        p.voltage = mean[0]; p.current = mean[1]; p.power = mean[2]
        p.dPlus = mean[3]; p.dMinus = mean[4]; p.cc1 = mean[5]; p.cc2 = mean[6]
        p.temperature = last.temperature
        p.phoneBattery = last.phoneBattery
        p.charge = Float(charge)
        p.energy = Float(energy)
        return p
    }
}
