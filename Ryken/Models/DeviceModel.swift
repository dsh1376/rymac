import Foundation
import Observation
import RykenCapture
import RykenChart
import RykenData
import RykenDevice
import RykenProtocol

/// Sampling rates of the original app: interval in ms and label.
enum SamplingRate: Int, CaseIterable, Identifiable {
    case sps1 = 1000, sps10 = 100, sps50 = 20, sps100 = 10
    var id: Int { rawValue }
    var label: String {
        switch self {
        case .sps1: "1 SPS"
        case .sps10: "10 SPS"
        case .sps50: "50 SPS"
        case .sps100: "100 SPS"
        }
    }
}

/// One tester as the UI sees it. Owns the session and its capture engine;
/// the engine consumes events in the background and the model copies its
/// snapshot at display rate.
@MainActor @Observable
final class DeviceModel: Identifiable {
    enum Phase: Equatable {
        case idle
        case connecting
        case online(DeviceIdentity)
        case failed(String)
        /// Unplugged; the model stays until the manager drops it.
        case removed
    }

    /// State that affects controls or window layout. It changes on device
    /// events and whole recording seconds, independently of frame polling.
    struct Presentation: Equatable {
        let hasReading: Bool
        let stalled: Bool
        let recordingSeconds: Int64?
        let protocolKind: ProtocolKind?

        init(_ snapshot: CaptureEngine.Snapshot = .init()) {
            hasReading = snapshot.latest != nil
            stalled = snapshot.stalled
            recordingSeconds = snapshot.recording.map { $0.elapsedMs / 1000 }
            protocolKind = snapshot.protocolCapture?.kind
        }
    }

    /// Live chart inputs change only when a recorded point reaches the plot.
    struct ChartUpdate: Equatable {
        let pointCount: Int
        let endMs: Int64
        let wallClockStart: Date?

        init(_ status: CaptureEngine.RecordingStatus) {
            pointCount = status.pointCount
            endMs = status.lastPointMs
            wallClockStart = status.wallClockStart
        }
    }

    nonisolated let id: String
    private(set) var info: TesterInfo
    private(set) var phase: Phase = .idle
    private(set) var snapshot = CaptureEngine.Snapshot()
    private(set) var presentation = Presentation()
    private(set) var chartUpdate: ChartUpdate?
    /// The last finished recording, kept for export and review.
    private(set) var lastRecording: Recording? {
        didSet { lastChartData = lastRecording.map { ChartData(recording: $0, pyramids: ChartData.pyramids(for: $0)) } }
    }
    /// `lastRecording` with its pyramids, for the chart.
    private(set) var lastChartData: ChartData?
    /// Rows of the protocol capture in progress or the last one.
    private(set) var protocolRows: ProtocolRowBuilder?
    /// The last finished protocol capture, kept for export.
    private(set) var lastProtocolLog: (log: ProtocolLog, framesRead: Int64, elapsedMs: Int64)?
    @ObservationIgnored private var protocolProcessed = 0
    @ObservationIgnored private var protocolStartedNs: UInt64 = 0
    private(set) var commandError: String?

    /// Replaced on every connection, so state from an ended session never leaks.
    @ObservationIgnored private(set) var engine = CaptureEngine()
    @ObservationIgnored private var session: DeviceSession?
    @ObservationIgnored private var consumer: Task<Void, Never>?
    @ObservationIgnored private var retiringSession: Task<Void, Never>?
    @ObservationIgnored private var poller: Task<Void, Never>?
    /// Called after connection, recording or capture state changes.
    @ObservationIgnored var onStateChange: (() -> Void)?

    init(info: TesterInfo) {
        self.info = info
        id = info.usbSerial
    }

    var identity: DeviceIdentity? { if case .online(let id) = phase { id } else { nil } }
    /// Identity from the last successful handshake; names the tester while offline.
    private(set) var lastIdentity: DeviceIdentity?
    var isOnline: Bool { identity != nil }
    var isRecording: Bool { presentation.recordingSeconds != nil }
    var title: String { (identity ?? lastIdentity).map { "RK-X3 \($0.serial)" } ?? "RK-X3 \(info.usbSerial)" }

    func connect() async {
        await retiringSession?.value
        guard session == nil, phase != .removed else { return }
        phase = .connecting
        commandError = nil
        let session: DeviceSession
        do {
            session = try DeviceSession.open(info)
        } catch {
            phase = .failed(error.description)
            return
        }
        self.session = session
        let engine = CaptureEngine()
        self.engine = engine
        applySnapshot(engine.snapshot())
        consumer = Task.detached(priority: .userInitiated) { await engine.consume(session.events) }
        startPolling()
        do {
            let id = try await session.connect()
            guard self.session === session else { return }
            lastIdentity = id
            phase = .online(id)
            onStateChange?()
        } catch {
            await session.close()
            guard self.session === session else { return }
            self.session = nil
            poller?.cancel()
            phase = .failed(error.description)
        }
    }

    /// Ends the host session (`AA 05 01`) and releases the device.
    func disconnect() async {
        await retiringSession?.value
        guard let session else { return }
        if isRecording { await stopRecording() }
        if isCapturingProtocol { await stopProtocol() }
        await session.close()
        guard self.session === session else { return }
        self.session = nil
        poller?.cancel()
        phase = .idle
        onStateChange?()
    }

    func startRecording(rate: SamplingRate, autoStop: AutoStop?, wallClock: Bool) async {
        guard let session, isOnline, !isRecording else { return }
        commandError = nil
        engine.startRecording(intervalMs: rate.rawValue, autoStop: autoStop, timeStyle: wallClock ? .wallClock : .elapsed)
        do {
            try await session.setSampling(enabled: true, intervalMs: UInt16(rate.rawValue))
        } catch {
            // Frames flow without the command too; record anyway and say so.
            commandError = error.description
        }
        refresh()
    }

    var isCapturingProtocol: Bool { presentation.protocolKind != nil }

    /// Starts a PD or UFCS capture. Only one runs at a time, as in the original.
    func startProtocol(_ kind: ProtocolKind) async {
        guard let session, isOnline else { return }
        if isCapturingProtocol { await stopProtocol() }
        commandError = nil
        protocolRows = ProtocolRowBuilder(kind: kind)
        protocolProcessed = 0
        protocolStartedNs = uptimeNanoseconds()
        engine.startProtocolCapture(kind: kind, startNs: protocolStartedNs)
        do {
            try await session.setProtocolMonitor(enabled: true, kind: kind)
        } catch {
            commandError = error.description
        }
        refresh()
    }

    func stopProtocol() async {
        guard let capture = snapshot.protocolCapture else { return }
        try? await session?.setProtocolMonitor(enabled: false, kind: capture.kind)
        keepProtocolCapture()
        refresh()
    }

    /// Ends a capture the device can no longer be told about, keeping its data.
    private func keepProtocolCapture() {
        pullProtocolRows()
        if let log = engine.stopProtocolCapture() {
            let elapsed = Int64((uptimeNanoseconds() - protocolStartedNs) / 1_000_000)
            lastProtocolLog = (log, Int64(log.messages.count), elapsed)
        }
    }

    /// True while a finished recording or capture would be lost if the model went away.
    var holdsData: Bool { lastRecording != nil || lastProtocolLog != nil }

    /// Takes the device again after it was unplugged and plugged back in.
    func revive(_ info: TesterInfo) {
        guard phase == .removed else { return }
        self.info = info
        phase = .idle
    }

    /// Adds messages that arrived since the last call to `protocolRows`.
    private func pullProtocolRows() {
        guard var builder = protocolRows else { return }
        let processed = protocolProcessed
        let fresh: (all: Bool, messages: [ProtocolMessage])? = engine.withProtocolLog { log in
            // The capture drops its oldest messages beyond its limit: start over.
            if log.messages.count < processed { return (true, log.messages) }
            return (false, Array(log.messages[processed...]))
        }
        guard let fresh, fresh.all || !fresh.messages.isEmpty else { return }
        if fresh.all { builder = ProtocolRowBuilder(kind: builder.kind); protocolProcessed = 0 }
        builder.append(fresh.messages)
        protocolProcessed += fresh.messages.count
        protocolRows = builder
    }

    func stopRecording() async {
        guard isRecording else { return }
        if let rec = engine.stopRecording() { lastRecording = rec }
        try? await session?.setSampling(enabled: false)
        refresh()
    }

    /// Stops capture and sends `AA 04 01`; the tester restarts as the
    /// `RKX3IAP` USB disk. The session then ends.
    func enterUpgradeMode() async throws {
        guard let session else { throw SessionError.notConnected }
        if isRecording { await stopRecording() }
        if isCapturingProtocol { await stopProtocol() }
        try await session.enterUpgradeMode()
        await session.close()
        self.session = nil
        phase = .idle
    }

    /// Called by the manager when IOKit reports the device gone.
    func markRemoved() {
        if let rec = engine.stopRecording() { lastRecording = rec }
        if engine.snapshot().protocolCapture != nil { keepProtocolCapture() }
        if let session {
            // The replacement shares the same serial and device lock. The
            // consumer ends after that lock is released, even if close is in flight.
            retiringSession = Task { [consumer] in
                await session.close()
                await consumer?.value
            }
        }
        session = nil
        phase = .removed
        poller?.cancel()
        refresh()
    }

    // MARK: Snapshot polling

    /// Display rate for live values: fast enough for smooth numbers, far
    /// below the tester's 125 frames per second.
    static let pollInterval: Duration = .milliseconds(40)

    private func startPolling() {
        poller?.cancel()
        poller = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.pollInterval)
                self?.refresh()
            }
        }
    }

    private func applySnapshot(_ snapshot: CaptureEngine.Snapshot) {
        self.snapshot = snapshot
        let presentation = Presentation(snapshot)
        if self.presentation != presentation { self.presentation = presentation }
        let chartUpdate = snapshot.recording.map(ChartUpdate.init)
        if self.chartUpdate != chartUpdate { self.chartUpdate = chartUpdate }
    }

    private func refresh() {
        let s = engine.snapshot()
        let wasActive = (isOnline, isRecording || isCapturingProtocol)
        defer { if wasActive != (isOnline, isRecording || isCapturingProtocol) { onStateChange?() } }
        if s != snapshot {
            if s.protocolCapture?.messageCount != snapshot.protocolCapture?.messageCount { pullProtocolRows() }
            applySnapshot(s)
        }
        if s.recording?.autoStopped == true { Task { await stopRecording() } }
        if let end = s.ended, end == .removed, phase != .removed, session != nil {
            if isRecording, let rec = engine.stopRecording() { lastRecording = rec }
            if isCapturingProtocol { keepProtocolCapture() }
            session = nil
            phase = .failed(String(localized: "设备连接已断开"))
            poller?.cancel()
            applySnapshot(engine.snapshot())
        }
    }
}
