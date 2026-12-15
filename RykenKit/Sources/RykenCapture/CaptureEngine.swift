import Foundation
import os
import RykenData
import RykenDevice
import RykenProtocol

/// Consumes one session's events off the main actor and keeps everything the
/// UI shows: the latest reading, the live trace, the recording, and protocol
/// capture.
///
/// The UI polls `snapshot()` at display rate instead of being called per
/// frame, and the chart reads point data inside `withLiveTrace`, so a frame
/// costs one lock and no main-actor work.
public final class CaptureEngine: @unchecked Sendable {
    private static let liveIntervalMs = 100

    /// Channels that get an LOD pyramid. `energyShare` depends on the last
    /// point, so the chart computes it from `energy`.
    public static let plottedChannels: [Channel] = Channel.allCases.filter { $0 != .energyShare }

    public struct LiveTraceStatus: Sendable, Equatable {
        public let pointCount: Int
        public let lastPointMs: Int64
        public let startDate: Date?
    }

    public struct RecordingStatus: Sendable, Equatable {
        public var pointCount: Int
        public var lastPointMs: Int64
        public var wallClockStart: Date?
        public var elapsedMs: Int64
        public var framesRead: Int64
        public var intervalMs: Int
        /// Ah and Wh through the latest frame.
        public var charge: Float
        public var energy: Float
        /// The auto-stop condition held; the recorder takes no more frames.
        public var autoStopped: Bool
        public let stats: Statistics

        public var chart: LiveTraceStatus {
            LiveTraceStatus(pointCount: pointCount, lastPointMs: lastPointMs, startDate: wallClockStart)
        }
    }

    public struct ProtocolStatus: Sendable, Equatable {
        public var kind: ProtocolKind
        public var messageCount: Int
        public var firstMessageID: Int
    }

    public struct ElectricalValues: Sendable, Equatable {
        public let voltage: Float
        public let current: Float
        public let power: Float
    }

    public struct Channels<Value: Sendable & Equatable>: Sendable, Equatable {
        public fileprivate(set) var voltage: Value
        public fileprivate(set) var current: Value
        public fileprivate(set) var power: Value
    }

    public struct Maximum: Sendable, Equatable {
        public let value: Float
        public let timeMs: Int64
    }

    public struct Peak: Sendable, Equatable {
        public let reading: Reading
        public let timeMs: Int64
    }

    /// Times are relative to this trace. Ties keep the first occurrence.
    public struct Statistics: Sendable, Equatable {
        public fileprivate(set) var intervalMs: Int
        public fileprivate(set) var maximums: Channels<Maximum>?
        public fileprivate(set) var peaks: Channels<Peak>?
        public fileprivate(set) var averages: ElectricalValues?

        fileprivate mutating func include(_ point: Point) {
            let v = Maximum(value: point.voltage, timeMs: point.timeMs)
            let i = Maximum(value: point.current, timeMs: point.timeMs)
            let p = Maximum(value: point.power, timeMs: point.timeMs)
            guard let previous = maximums else {
                maximums = Channels(voltage: v, current: i, power: p)
                return
            }
            if v.value > previous.voltage.value { maximums?.voltage = v }
            if i.value > previous.current.value { maximums?.current = i }
            if p.value > previous.power.value { maximums?.power = p }
        }

        fileprivate mutating func include(_ frame: Peak, recorder: Recorder) {
            let r = frame.reading
            if let previous = peaks {
                if r.voltage > previous.voltage.reading.voltage { peaks?.voltage = frame }
                if r.current > previous.current.reading.current { peaks?.current = frame }
                if r.power > previous.power.reading.power { peaks?.power = frame }
            } else {
                peaks = Channels(voltage: frame, current: frame, power: frame)
            }
            let hours = Double(recorder.integratedMs) / 3_600_000
            averages = hours > 0
                ? ElectricalValues(voltage: Float(recorder.voltHours / hours), current: Float(recorder.charge / hours),
                                   power: Float(recorder.energy / hours))
                : ElectricalValues(voltage: r.voltage, current: r.current, power: r.power)
        }
    }

    public struct FinishedRecording: Sendable {
        public let recording: Recording
        public let stats: Statistics
    }

    public struct Snapshot: Sendable, Equatable {
        public var latest: Reading?
        /// Unweighted means since connection or the last chart reset.
        public var averages: ElectricalValues?
        /// Raw peaks since connection or the last chart reset.
        public var maximums: ElectricalValues? {
            connectionStats.peaks.map {
                ElectricalValues(voltage: $0.voltage.reading.voltage, current: $0.current.reading.current,
                                 power: $0.power.reading.power)
            }
        }
        public var connectionStats = Statistics(intervalMs: CaptureEngine.liveIntervalMs)
        public var liveTrace: LiveTraceStatus?
        /// Measurement frames received in the last full second.
        public var framesPerSecond: Int = 0
        public var recording: RecordingStatus?
        public var protocolCapture: ProtocolStatus?
        public var stalled = false
        public var ended: SessionEnd?
        /// Changes whenever recorded or protocol data changes.
        public var version = 0

        public init() {}
    }

    struct Trace {
        var recorder: Recorder
        let startNs: UInt64
        var stats: Statistics

        init(recorder: Recorder, startNs: UInt64) {
            self.recorder = recorder
            self.startNs = startNs
            stats = Statistics(intervalMs: recorder.recording.intervalMs)
        }

        @discardableResult
        mutating func add(_ reading: Reading, at ns: UInt64) -> Bool {
            guard ns >= startNs, !recorder.stopped else { return false }
            let ms = Int64((ns - startNs) / 1_000_000)
            let count = recorder.recording.count
            let appended = recorder.add(reading, atMs: ms)
            stats.include(Peak(reading: reading, timeMs: ms), recorder: recorder)
            if appended { updateMaximums(from: count) }
            return appended
        }

        // Auto-stop can flush two bins. Merging replaces all prior point values.
        mutating func updateMaximums(from count: Int) {
            let rec = recorder.recording
            var start = count
            if stats.intervalMs != rec.intervalMs {
                stats.intervalMs = rec.intervalMs
                stats.maximums = nil
                start = 0
            }
            for index in start..<rec.count { stats.include(rec[index]) }
        }

        mutating func finish() -> FinishedRecording {
            let count = recorder.recording.count
            recorder.finish()
            updateMaximums(from: count)
            return FinishedRecording(recording: recorder.recording, stats: stats)
        }
    }

    struct State {
        var snapshot = Snapshot()
        var liveTrace: Trace?
        var liveResetNs: UInt64 = 0
        var livePyramids = Dictionary(uniqueKeysWithValues: plottedChannels.map { ($0, MinMaxPyramid()) })
        var recording: Trace?
        var liveVoltageSum: Double = 0
        var liveCurrentSum: Double = 0
        var livePowerSum: Double = 0
        var liveReadingCount: Int = 0
        var protocolLog: ProtocolLog?
        var nextProtocolMessageID = 0
        var protocolStartNs: UInt64 = 0
        var protocolLastBusSampleNs: UInt64?
        var secondStartNs: UInt64 = 0
        var framesThisSecond = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    public init() {}

    /// Handles events until the stream ends. Run it in a background task.
    public func consume(_ events: AsyncStream<DeviceEvent>) async {
        for await event in events {
            state.withLock { Self.handle(event, &$0) }
        }
    }

    public func snapshot() -> Snapshot { state.withLock { $0.snapshot } }

    /// Read the in-memory chart for this connection. Keep `body` short.
    public func withLiveTrace<T>(_ body: (Recording, [Channel: MinMaxPyramid]) -> T) -> T? {
        state.withLockUnchecked { s in s.liveTrace.map { body($0.recorder.recording, s.livePyramids) } }
    }

    /// Keep NOW and both capture streams. Queued frames still belong to the
    /// recording, but the connection chart starts at the first post-reset frame.
    public func resetConnectionTrace(at ns: UInt64 = uptimeNanoseconds()) {
        state.withLock { s in
            s.liveResetNs = ns
            s.liveTrace = nil
            s.livePyramids = Dictionary(uniqueKeysWithValues: Self.plottedChannels.map { ($0, MinMaxPyramid()) })
            s.liveVoltageSum = 0
            s.liveCurrentSum = 0
            s.livePowerSum = 0
            s.liveReadingCount = 0
            s.snapshot.liveTrace = nil
            s.snapshot.averages = nil
            s.snapshot.connectionStats = Statistics(intervalMs: CaptureEngine.liveIntervalMs)
            s.snapshot.version += 1
        }
    }

    // MARK: Recording

    /// Starts a new recording; frames from now on are binned at `intervalMs`.
    public func startRecording(intervalMs: Int, autoStop: AutoStop? = nil, timeStyle: TimeStyle = .elapsed,
                               title: String = "Real-time Test Chart", startDate: Date = Date(),
                               byteLimit: Int = 100 << 20, startNs: UInt64 = uptimeNanoseconds()) {
        state.withLock { s in
            var recorder = Recorder(intervalMs: intervalMs, title: title, startDate: startDate, timeStyle: timeStyle,
                                    byteLimit: byteLimit)
            recorder.autoStop = autoStop
            s.recording = Trace(recorder: recorder, startNs: startNs)
            Self.updateRecordingStatus(&s)
        }
    }

    /// Ends the recording and returns it with the last partial bin written.
    @discardableResult
    public func stopRecording() -> Recording? {
        finishRecording()?.recording
    }

    /// Detach under the lock and flush the final bin before freezing both results.
    public func finishRecording() -> FinishedRecording? {
        var trace = state.withLock { s -> Trace? in
            guard let trace = s.recording else { return nil }
            s.recording = nil
            s.snapshot.recording = nil
            s.snapshot.version += 1
            return trace
        }
        return trace?.finish()
    }

    /// Use only for the current draw so appending the next point can reuse the buffers.
    public func recordingPoints() -> Recording? {
        state.withLock { $0.recording?.recorder.recording }
    }

    /// Reads a snapshot of the active recording. Each call builds its pyramids
    /// outside the lock in O(n) time. Use `withLiveTrace` for repeated drawing.
    public func withRecording<T>(_ body: (Recording, [Channel: MinMaxPyramid]) -> T) -> T? {
        guard let recording = recordingPoints() else { return nil }
        let pyramids = Dictionary(uniqueKeysWithValues: Self.plottedChannels.map {
            ($0, MinMaxPyramid(recording.values($0)))
        })
        return body(recording, pyramids)
    }

    // MARK: Protocol capture

    public func startProtocolCapture(kind: ProtocolKind, startNs: UInt64 = uptimeNanoseconds()) {
        state.withLock { s in
            s.protocolLog = ProtocolLog(kind: kind)
            s.protocolStartNs = startNs
            s.protocolLastBusSampleNs = nil
            if let latest = s.snapshot.latest { Self.sampleProtocolBus(latest, at: startNs, &s) }
            s.snapshot.protocolCapture = ProtocolStatus(kind: kind, messageCount: 0, firstMessageID: s.nextProtocolMessageID)
            s.snapshot.version += 1
        }
    }

    @discardableResult
    public func stopProtocolCapture() -> ProtocolLog? {
        state.withLock { s in
            defer {
                s.protocolLog = nil
                s.snapshot.protocolCapture = nil
                s.snapshot.version += 1
            }
            return s.protocolLog
        }
    }

    /// Read the protocol capture and the ID of its first retained message.
    public func withProtocolLog<T>(_ body: (ProtocolLog, Int) -> T) -> T? {
        state.withLockUnchecked { s in
            guard let log = s.protocolLog, let status = s.snapshot.protocolCapture else { return nil }
            return body(log, status.firstMessageID)
        }
    }

    // MARK: Event handling

    /// Most messages kept in a live protocol capture; the oldest quarter is
    /// dropped beyond this, as the original does (20000, drop 5000).
    static let protocolMessageLimit = 20_000
    /// Retain a 10 SPS bus trace for older RYKEN readers of .rpd and .rud files.
    private static let protocolBusIntervalNs: UInt64 = 100_000_000
    private static let protocolBusLimit = 20_000

    static func handle(_ event: DeviceEvent, _ s: inout State) {
        switch event {
        case .reading(let r, let ns):
            s.snapshot.latest = r
            s.snapshot.stalled = false
            countFrame(ns, &s)
            sampleProtocolBus(r, at: ns, &s)
            updateLiveTrace(r, at: ns, &s)
            guard s.recording != nil else { return }
            s.recording?.add(r, at: ns)
            updateRecordingStatus(&s)
        case .protocolMessage(let bytes, let ns):
            guard s.protocolLog != nil, ns >= s.protocolStartNs else { return }
            let ms = Int64((ns - s.protocolStartNs) / 1_000_000)
            let latest = s.snapshot.latest
            s.protocolLog!.messages.append(ProtocolMessage(bytes: bytes, time: TimeText.elapsed(milliseconds: ms),
                                                           voltage: latest?.voltage ?? 0, current: latest?.current ?? 0))
            s.nextProtocolMessageID += 1
            if s.protocolLog!.messages.count > protocolMessageLimit {
                s.protocolLog!.messages.removeFirst(protocolMessageLimit / 4)
            }
            s.snapshot.protocolCapture?.messageCount = s.protocolLog!.messages.count
            s.snapshot.protocolCapture?.firstMessageID = s.nextProtocolMessageID - s.protocolLog!.messages.count
            s.snapshot.version += 1
        case .accepted:
            break
        case .stalled:
            s.snapshot.stalled = true
            s.snapshot.framesPerSecond = 0
            s.framesThisSecond = 0
            s.recording?.recorder.resetAutoStopTimer()
        case .ended(let end):
            s.snapshot.ended = end
        }
    }

    private static func updateLiveTrace(_ reading: Reading, at ns: UInt64, _ s: inout State) {
        guard ns >= s.liveResetNs else { return }
        let power = reading.power
        if power.isFinite {
            s.liveVoltageSum += Double(reading.voltage)
            s.liveCurrentSum += Double(reading.current)
            s.livePowerSum += Double(power)
            s.liveReadingCount += 1
            let count = Double(s.liveReadingCount)
            s.snapshot.averages = ElectricalValues(voltage: Float(s.liveVoltageSum / count),
                                                   current: Float(s.liveCurrentSum / count),
                                                   power: Float(s.livePowerSum / count))
        }

        if s.liveTrace == nil {
            // Start at 10 samples/s and keep the full connection in bounded memory.
            let recorder = Recorder(intervalMs: liveIntervalMs, byteLimit: 8 << 20)
            s.liveTrace = Trace(recorder: recorder, startNs: ns)
        }
        let appended = s.liveTrace!.add(reading, at: ns)
        s.snapshot.connectionStats = s.liveTrace!.stats
        if appended || s.snapshot.liveTrace == nil {
            let trace = s.liveTrace!.recorder.recording
            if appended { appendToPyramids(trace, to: &s.livePyramids) }
            s.snapshot.liveTrace = LiveTraceStatus(pointCount: trace.count, lastPointMs: trace.time.last ?? 0,
                                                   startDate: trace.startDate)
        }
    }

    private static func sampleProtocolBus(_ reading: Reading, at ns: UInt64, _ s: inout State) {
        guard s.protocolLog != nil, ns >= s.protocolStartNs else { return }
        if let previous = s.protocolLastBusSampleNs, ns < previous + protocolBusIntervalNs { return }
        let ms = Int64((ns - s.protocolStartNs) / 1_000_000)
        s.protocolLog!.bus.append(BusSample(voltage: reading.voltage, current: reading.current,
                                            cc1: reading.cc1, cc2: reading.cc2,
                                            dPlus: reading.dPlus, dMinus: reading.dMinus,
                                            time: TimeText.elapsed(milliseconds: ms)))
        s.protocolLastBusSampleNs = ns
        if s.protocolLog!.bus.count > protocolBusLimit {
            s.protocolLog!.bus.removeFirst(protocolBusLimit / 4)
        }
    }

    static func countFrame(_ ns: UInt64, _ s: inout State) {
        // A frame time before the window start would underflow the subtraction below.
        if s.framesThisSecond == 0 || ns < s.secondStartNs {
            s.secondStartNs = ns
            s.framesThisSecond = 0
        }
        if ns - s.secondStartNs >= 1_000_000_000 {
            s.snapshot.framesPerSecond = s.framesThisSecond
            s.framesThisSecond = 0
            s.secondStartNs = ns
        }
        s.framesThisSecond += 1
    }

    private static func appendToPyramids(_ rec: Recording, to pyramids: inout [Channel: MinMaxPyramid]) {
        let count = rec.count
        // The recorder halved its resolution: rebuild from the merged points.
        if let first = pyramids.first?.value, first.count >= count {
            for c in plottedChannels { pyramids[c] = MinMaxPyramid(rec.values(c)) }
            return
        }
        let last = rec[count - 1]
        for c in plottedChannels {
            let v: Float = switch c {
            case .voltage: last.voltage
            case .current: last.current
            case .power: last.power
            case .dPlus: last.dPlus
            case .dMinus: last.dMinus
            case .cc1: last.cc1
            case .cc2: last.cc2
            case .temperature: last.temperature.map(Float.init) ?? .nan
            case .phoneBattery: last.phoneBattery
            case .charge: last.charge
            case .energy: last.energy
            case .energyShare: 0
            }
            pyramids[c]!.append(v)
        }
    }

    static func updateRecordingStatus(_ s: inout State) {
        guard let trace = s.recording else { return }
        let recorder = trace.recorder
        let rec = recorder.recording
        let status = RecordingStatus(pointCount: rec.count, lastPointMs: rec.time.last ?? 0,
                                     wallClockStart: rec.timeStyle == .wallClock ? rec.startDate : nil,
                                     elapsedMs: rec.elapsedMs, framesRead: rec.framesRead,
                                     intervalMs: rec.intervalMs, charge: Float(recorder.charge), energy: Float(recorder.energy),
                                     autoStopped: recorder.stopped, stats: trace.stats)
        if s.snapshot.recording?.pointCount != status.pointCount { s.snapshot.version += 1 }
        s.snapshot.recording = status
    }
}
