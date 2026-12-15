import Foundation
import Observation
import RykenCapture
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

    nonisolated let id: String
    private(set) var info: TesterInfo
    private(set) var phase: Phase = .idle
    private(set) var snapshot = CaptureEngine.Snapshot()
    private(set) var presentation = Presentation()
    /// Live chart inputs change only when a plotted point reaches the chart.
    private(set) var chartUpdate: CaptureEngine.LiveTraceStatus?
    private(set) var recordingUpdate: CaptureEngine.LiveTraceStatus?
    private(set) var finished: CaptureEngine.FinishedRecording?
    var lastRecording: Recording? { finished?.recording }

    enum Scope { case connection, recording }
    var scope: Scope = .connection {
        didSet { if scope != oldValue { chartFocus = nil } }
    }
    var chartFocus: ChartMarker?
    private(set) var recordingID = UUID()
    private(set) var connectionTraceID = UUID()
    /// Rows of the protocol capture in progress or the last one.
    private(set) var protocolRows: ProtocolRowBuilder?
    /// The last finished protocol capture, kept for export.
    private(set) var lastProtocolLog: (log: ProtocolLog, framesRead: Int64, elapsedMs: Int64)?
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
        scope = .connection
        chartFocus = nil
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
            return
        }
        do {
            try await session.setSampling(enabled: true)
        } catch {
            // Firmware can stream after the handshake even without an acknowledgement.
            if self.session === session, isOnline { commandError = error.description }
        }
    }

    /// Ends the host session (`AA 05 01`) and releases the device.
    func disconnect() async {
        await retiringSession?.value
        guard let session else { return }
        if isRecording { stopRecording() }
        if isCapturingProtocol { await stopProtocol() }
        await session.close()
        guard self.session === session else { return }
        self.session = nil
        poller?.cancel()
        phase = .idle
        onStateChange?()
    }

    func resetConnectionTrace() {
        guard scope == .connection else { return }
        engine.resetConnectionTrace()
        chartFocus = nil
        connectionTraceID = UUID()
        refresh()
    }

    func startRecording(rate: SamplingRate, autoStop: AutoStop?, wallClock: Bool) {
        guard isOnline, !isRecording else { return }
        recordingID = UUID()
        chartFocus = nil
        scope = .recording
        engine.startRecording(intervalMs: rate.rawValue, autoStop: autoStop, timeStyle: wallClock ? .wallClock : .elapsed)
        refresh()
    }

    var isCapturingProtocol: Bool { presentation.protocolKind != nil }

    /// Starts a PD or UFCS capture. Only one runs at a time, as in the original.
    func startProtocol(_ kind: ProtocolKind) async {
        guard let session, isOnline else { return }
        if isCapturingProtocol { await stopProtocol() }
        commandError = nil
        protocolRows = ProtocolRowBuilder(kind: kind)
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
        let fresh: (firstID: Int, rebuild: Bool, messages: [ProtocolMessage])? = engine.withProtocolLog { log, firstID in
            let rebuild = (builder.rows.first?.id ?? builder.nextID) != firstID
            let offset = rebuild ? 0 : builder.nextID - firstID
            return (firstID, rebuild, Array(log.messages.dropFirst(offset)))
        }
        guard let fresh, fresh.rebuild || !fresh.messages.isEmpty else { return }
        if fresh.rebuild { builder = ProtocolRowBuilder(kind: builder.kind, firstID: fresh.firstID) }
        builder.append(fresh.messages)
        protocolRows = builder
    }

    func stopRecording() {
        guard let result = engine.finishRecording() else { return }
        finished = result
        refresh()
    }

    /// Stops capture and sends `AA 04 01`; the tester restarts as the
    /// `RKX3IAP` USB disk. The session then ends.
    func enterUpgradeMode() async throws {
        guard let session else { throw SessionError.notConnected }
        if isRecording { stopRecording() }
        if isCapturingProtocol { await stopProtocol() }
        try await session.enterUpgradeMode()
        await session.close()
        self.session = nil
        phase = .idle
    }

    // MARK: Tester tools

    /// Why offline records and eMarker profiles cannot be used now, or nil.
    /// The tester pauses its readings while it answers these commands.
    var toolsUnavailableReason: String? {
        guard let identity else { return String(localized: "设备未连接") }
        guard info.product == "RK-X3", identity.firmwareVersion == "V2.01" else {
            return String(localized: "离线记录和 eMarker 档案只支持 RK-X3 固件 V2.01。")
        }
        if isRecording || isCapturingProtocol { return String(localized: "请先停止录制和协议抓包。") }
        return nil
    }

    private func toolSession() throws -> DeviceSession {
        guard let session, toolsUnavailableReason == nil else { throw DeviceToolError.unavailable }
        return session
    }

    /// Counters of the current connection.
    func linkDiagnostics() async -> LinkDiagnostics? { await session?.diagnostics }

    func offlineRecords() async throws -> [OfflineRecord] { try await toolSession().offlineRecords() }

    func download(_ record: OfflineRecord, progress: @escaping @Sendable (Int) -> Void) async throws -> Data {
        try await toolSession().download(record, progress: progress)
    }

    func markerProfiles() async throws -> [MarkerProfile] { try await toolSession().markerProfiles() }

    func saveProfile(_ entry: MarkerProfile, replacing snapshot: [MarkerProfile]) async throws -> [MarkerProfile] {
        try await toolSession().saveProfile(entry, replacing: snapshot)
    }

    /// Called by the manager when IOKit reports the device gone.
    func markRemoved() {
        if let result = engine.finishRecording() { finished = result }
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
        if let marker = chartFocus, !marker.isPeak {
            let interval = scope == .connection ? snapshot.connectionStats.intervalMs
                : (snapshot.recording?.stats ?? finished?.stats)?.intervalMs
            if interval != marker.intervalMs { chartFocus = nil }
        }
        self.snapshot = snapshot
        let presentation = Presentation(snapshot)
        if self.presentation != presentation { self.presentation = presentation }
        if recordingUpdate != snapshot.recording?.chart { recordingUpdate = snapshot.recording?.chart }
        if chartUpdate != snapshot.liveTrace { chartUpdate = snapshot.liveTrace }
    }

    private func refresh() {
        var s = engine.snapshot()
        let wasActive = (isOnline, isRecording || isCapturingProtocol)
        defer { if wasActive != (isOnline, isRecording || isCapturingProtocol) { onStateChange?() } }
        if s.recording?.autoStopped == true, let result = engine.finishRecording() {
            finished = result
            s = engine.snapshot()
        }
        if s != snapshot {
            if s.protocolCapture != snapshot.protocolCapture { pullProtocolRows() }
            applySnapshot(s)
        }
        if let end = s.ended, end == .removed, phase != .removed, session != nil {
            if isRecording, let result = engine.finishRecording() { finished = result }
            if isCapturingProtocol { keepProtocolCapture() }
            session = nil
            phase = .failed(String(localized: "设备连接已断开"))
            poller?.cancel()
            applySnapshot(engine.snapshot())
        }
    }
}
