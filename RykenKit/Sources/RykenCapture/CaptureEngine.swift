import Foundation
import os
import RykenData
import RykenDevice
import RykenProtocol

/// Consumes one session's events off the main actor and keeps everything the
/// UI shows: the latest reading, the recording with its LOD pyramids, and the
/// protocol capture.
///
/// The UI polls `snapshot()` at display rate instead of being called per
/// frame, and the chart reads point data inside `withRecording`, so a frame
/// costs one lock and no main-actor work.
public final class CaptureEngine: @unchecked Sendable {
    /// Channels that get an LOD pyramid. `energyShare` depends on the last
    /// point, so the chart computes it from `energy`.
    public static let plottedChannels: [Channel] = Channel.allCases.filter { $0 != .energyShare }

    public struct RecordingStatus: Sendable, Equatable {
        public var pointCount: Int
        public var lastPointMs: Int64
        public var wallClockStart: Date?
        public var elapsedMs: Int64
        public var framesRead: Int64
        public var intervalMs: Int
        /// Ah and Wh at the last point.
        public var charge: Float
        public var energy: Float
        /// The auto-stop condition held; the recorder takes no more frames.
        public var autoStopped: Bool
    }

    public struct ProtocolStatus: Sendable, Equatable {
        public var kind: ProtocolKind
        public var messageCount: Int
    }

    public struct Snapshot: Sendable, Equatable {
        public var latest: Reading?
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

    struct State {
        var snapshot = Snapshot()
        var recorder: Recorder?
        var recordingStartNs: UInt64 = 0
        var pyramids: [Channel: MinMaxPyramid] = [:]
        var protocolLog: ProtocolLog?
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

    // MARK: Recording

    /// Starts a new recording; frames from now on are binned at `intervalMs`.
    public func startRecording(intervalMs: Int, autoStop: AutoStop? = nil, timeStyle: TimeStyle = .elapsed,
                               title: String = "Real-time Test Chart", startDate: Date = Date(),
                               byteLimit: Int = 100 << 20, startNs: UInt64 = uptimeNanoseconds()) {
        state.withLock { s in
            var recorder = Recorder(intervalMs: intervalMs, title: title, startDate: startDate, timeStyle: timeStyle,
                                    byteLimit: byteLimit)
            recorder.autoStop = autoStop
            s.recorder = recorder
            s.recordingStartNs = startNs
            s.pyramids = Dictionary(uniqueKeysWithValues: Self.plottedChannels.map { ($0, MinMaxPyramid()) })
            Self.updateRecordingStatus(&s)
        }
    }

    /// Ends the recording and returns it with the last partial bin written.
    @discardableResult
    public func stopRecording() -> Recording? {
        state.withLock { s in
            guard var recorder = s.recorder else { return nil }
            recorder.finish()
            s.recorder = nil
            s.pyramids = [:]
            s.snapshot.recording = nil
            s.snapshot.version += 1
            return recorder.recording
        }
    }

    /// Read access to the live recording and its pyramids. Keep `body` short:
    /// it blocks the event consumer.
    public func withRecording<T>(_ body: (Recording, [Channel: MinMaxPyramid]) -> T) -> T? {
        state.withLockUnchecked { s in s.recorder.map { body($0.recording, s.pyramids) } }
    }

    // MARK: Protocol capture

    public func startProtocolCapture(kind: ProtocolKind, startNs: UInt64 = uptimeNanoseconds()) {
        state.withLock { s in
            s.protocolLog = ProtocolLog(kind: kind)
            s.protocolStartNs = startNs
            s.protocolLastBusSampleNs = nil
            if let latest = s.snapshot.latest { Self.sampleProtocolBus(latest, at: startNs, &s) }
            s.snapshot.protocolCapture = ProtocolStatus(kind: kind, messageCount: 0)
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

    /// Read access to the protocol capture in progress.
    public func withProtocolLog<T>(_ body: (ProtocolLog) -> T) -> T? {
        state.withLockUnchecked { s in s.protocolLog.map(body) }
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
            guard s.recorder != nil, ns >= s.recordingStartNs else { return }
            let ms = Int64((ns - s.recordingStartNs) / 1_000_000)
            if s.recorder!.add(r, atMs: ms) { appendToPyramids(&s) }
            updateRecordingStatus(&s)
        case .protocolMessage(let bytes, let ns):
            guard s.protocolLog != nil else { return }
            let ms = Int64((ns >= s.protocolStartNs ? ns - s.protocolStartNs : 0) / 1_000_000)
            let latest = s.snapshot.latest
            s.protocolLog!.messages.append(ProtocolMessage(bytes: bytes, time: TimeText.elapsed(milliseconds: ms),
                                                           voltage: latest?.voltage ?? 0, current: latest?.current ?? 0))
            if s.protocolLog!.messages.count > protocolMessageLimit {
                s.protocolLog!.messages.removeFirst(protocolMessageLimit / 4)
            }
            s.snapshot.protocolCapture?.messageCount = s.protocolLog!.messages.count
            s.snapshot.version += 1
        case .accepted:
            break
        case .stalled:
            s.snapshot.stalled = true
        case .ended(let end):
            s.snapshot.ended = end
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

    static func appendToPyramids(_ s: inout State) {
        let rec = s.recorder!.recording
        let count = rec.count
        // The recorder halved its resolution: rebuild from the merged points.
        if let first = s.pyramids.first?.value, first.count >= count {
            for c in plottedChannels { s.pyramids[c] = MinMaxPyramid(rec.values(c)) }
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
            s.pyramids[c]!.append(v)
        }
    }

    static func updateRecordingStatus(_ s: inout State) {
        guard let recorder = s.recorder else { return }
        let rec = recorder.recording
        let last = rec.isEmpty ? nil : rec[rec.count - 1]
        let status = RecordingStatus(pointCount: rec.count, lastPointMs: last?.timeMs ?? 0,
                                     wallClockStart: rec.timeStyle == .wallClock ? rec.startDate : nil,
                                     elapsedMs: rec.elapsedMs, framesRead: rec.framesRead,
                                     intervalMs: rec.intervalMs, charge: last?.charge ?? 0, energy: last?.energy ?? 0,
                                     autoStopped: recorder.stopped)
        if s.snapshot.recording?.pointCount != status.pointCount { s.snapshot.version += 1 }
        s.snapshot.recording = status
    }
}
