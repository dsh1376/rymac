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

    public struct Snapshot: Sendable, Equatable {
        public var latest: Reading?
        /// Means of the measurement frames received during this connection.
        public var averages: ElectricalValues?
        /// Highest measured value of each quantity during this connection.
        public var maximums: ElectricalValues?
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
        var pyramids = Dictionary(uniqueKeysWithValues: plottedChannels.map { ($0, MinMaxPyramid()) })

        @discardableResult
        mutating func add(_ reading: Reading, at ns: UInt64) -> Bool {
            guard ns >= startNs else { return false }
            let ms = Int64((ns - startNs) / 1_000_000)
            guard recorder.add(reading, atMs: ms) else { return false }
            appendToPyramids(recorder.recording, to: &pyramids)
            return true
        }
    }

    struct State {
        var snapshot = Snapshot()
        var liveTrace: Trace?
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
        state.withLockUnchecked { s in s.liveTrace.map { body($0.recorder.recording, $0.pyramids) } }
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
        state.withLock { s in
            guard var recorder = s.recording?.recorder else { return nil }
            recorder.finish()
            s.recording = nil
            s.snapshot.recording = nil
            s.snapshot.version += 1
            return recorder.recording
        }
    }

    /// Read access to the active recording and its pyramids. Keep `body` short:
    /// it blocks the event consumer.
    public func withRecording<T>(_ body: (Recording, [Channel: MinMaxPyramid]) -> T) -> T? {
        state.withLockUnchecked { s in s.recording.map { body($0.recorder.recording, $0.pyramids) } }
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
            guard s.protocolLog != nil else { return }
            let ms = Int64((ns >= s.protocolStartNs ? ns - s.protocolStartNs : 0) / 1_000_000)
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
            s.recording?.recorder.resetAutoStopTimer()
        case .ended(let end):
            s.snapshot.ended = end
        }
    }

    private static func updateLiveTrace(_ reading: Reading, at ns: UInt64, _ s: inout State) {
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
            let previous = s.snapshot.maximums
            s.snapshot.maximums = ElectricalValues(voltage: max(previous?.voltage ?? reading.voltage, reading.voltage),
                                                   current: max(previous?.current ?? reading.current, reading.current),
                                                   power: max(previous?.power ?? power, power))
        }

        if s.liveTrace == nil {
            // Start at 10 samples/s and keep the full connection in bounded memory.
            let recorder = Recorder(intervalMs: 100, byteLimit: 8 << 20)
            s.liveTrace = Trace(recorder: recorder, startNs: ns)
        }
        let appended = s.liveTrace!.add(reading, at: ns)
        if appended || s.snapshot.liveTrace == nil {
            let trace = s.liveTrace!.recorder.recording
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
        if s.secondStartNs == 0 { s.secondStartNs = ns }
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
        guard let recorder = s.recording?.recorder else { return }
        let rec = recorder.recording
        let status = RecordingStatus(pointCount: rec.count, lastPointMs: rec.time.last ?? 0,
                                     wallClockStart: rec.timeStyle == .wallClock ? rec.startDate : nil,
                                     elapsedMs: rec.elapsedMs, framesRead: rec.framesRead,
                                     intervalMs: rec.intervalMs, charge: Float(recorder.charge), energy: Float(recorder.energy),
                                     autoStopped: recorder.stopped)
        if s.snapshot.recording?.pointCount != status.pointCount { s.snapshot.version += 1 }
        s.snapshot.recording = status
    }
}
