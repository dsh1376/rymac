import Foundation
import RykenProtocol

/// The byte channel a session talks over. `HIDConnection` is the real one;
/// tests use a fake.
public protocol TesterTransport: AnyObject, Sendable {
    var info: TesterInfo { get }
    var reports: AsyncStream<HIDReport> { get }
    func send(_ packet: [UInt8]) throws(TransportError)
    func close()
}

extension HIDConnection: TesterTransport {}

public enum DeviceEvent: Sendable {
    /// A 0x20 measurement frame. The tester streams these from the handshake on,
    /// about 125 per second after sampling is enabled.
    case reading(Reading, uptimeNanoseconds: UInt64)
    /// The payload of a 0x30 frame: one captured PD or UFCS message.
    case protocolMessage([UInt8], uptimeNanoseconds: UInt64)
    /// The tester answered "accept" to a sampling or monitor command.
    case accepted(Command)
    /// Sampling is on but no measurement arrived for `stallTimeout`.
    case stalled
    /// Last event. The session is closed and the device lock is released.
    case ended(SessionEnd)
}

public enum SessionEnd: Sendable, Equatable {
    /// `close()` was called.
    case closed
    /// The device was unplugged or stopped accepting writes.
    case removed
}

public enum SessionError: Error, Equatable, CustomStringConvertible {
    case lock(DeviceLock.Failure)
    case transport(TransportError)
    case handshake(HandshakeError)
    case noHandshakeResponse
    /// The tester did not answer "accept" to a command after several tries.
    case noAccept(Command)
    /// The tester reports that another host session is active.
    case inUse(DeviceIdentity)
    case notConnected

    public var description: String {
        switch self {
        case .lock(let f): f.description
        case .transport(let e): e.description
        case .handshake(let e): e.description
        case .noHandshakeResponse: String(localized: "设备未响应握手", bundle: .module)
        case .noAccept: String(localized: "设备未确认命令", bundle: .module)
        case .inUse: String(localized: "设备正被其他主机使用", bundle: .module)
        case .notConnected: String(localized: "设备未连接", bundle: .module)
        }
    }
}

/// One connected tester: lock, handshake, 1 s heartbeat, commands, and the
/// event stream. Close it with `close()`, which sends `AA 05 01` so the tester
/// ends its host session at once instead of waiting for the heartbeat timeout.
public actor DeviceSession {
    public nonisolated let info: TesterInfo
    /// Events in arrival order; ends with `.ended`.
    public nonisolated let events: AsyncStream<DeviceEvent>
    public private(set) var identity: DeviceIdentity?
    public private(set) var isSampling = false

    private let transport: any TesterTransport
    private var lock: DeviceLock?
    private let sink: AsyncStream<DeviceEvent>.Continuation
    private let heartbeatInterval: Duration
    private let stallTimeoutNs: UInt64
    private var pump: Task<Void, Never>?
    private var heartbeat: Task<Void, Never>?
    private var handshakeResponses: [[UInt8]] = []
    private var lastMeasurementNs: UInt64 = 0
    private var stallReported = false
    private var writeFailures = 0
    private var acceptCounts: [UInt8: Int] = [:]
    private var ended = false

    /// Takes the device lock and opens the tester. Call `connect()` next.
    public static func open(_ info: TesterInfo) throws(SessionError) -> DeviceSession {
        let lock: DeviceLock
        do { lock = try DeviceLock(usbSerial: info.usbSerial) } catch { throw .lock(error) }
        let connection: HIDConnection
        do { connection = try HIDConnection.open(usbSerial: info.usbSerial) } catch { throw .transport(error) }
        return DeviceSession(transport: connection, lock: lock)
    }

    public init(transport: any TesterTransport, lock: DeviceLock?,
                heartbeatInterval: Duration = .seconds(1), stallTimeout: Duration = .seconds(3)) {
        self.info = transport.info
        self.transport = transport
        self.lock = lock
        self.heartbeatInterval = heartbeatInterval
        let c = stallTimeout.components
        self.stallTimeoutNs = UInt64(c.seconds) * 1_000_000_000 + UInt64(c.attoseconds / 1_000_000_000)
        (events, sink) = AsyncStream.makeStream(of: DeviceEvent.self, bufferingPolicy: .bufferingNewest(16_384))
    }

    /// Handshake, then "ready", then the heartbeat. Tries `attempts` times,
    /// waiting `timeout` for each answer.
    @discardableResult
    public func connect(date: Date = Date(), attempts: Int = 3, timeout: Duration = .seconds(1)) async throws(SessionError) -> DeviceIdentity {
        guard !ended else { throw .notConnected }
        if let identity { return identity }
        startPump()
        let sent = HandshakeDate(date: date)
        for _ in 0..<max(attempts, 1) {
            handshakeResponses.removeAll()
            try send(Handshake.request(sent))
            let deadline = ContinuousClock.now + timeout
            while handshakeResponses.isEmpty && ContinuousClock.now < deadline && !ended {
                try? await Task.sleep(for: .milliseconds(5))
            }
            guard let response = handshakeResponses.first else { continue }
            let result: HandshakeResult
            do { result = try Handshake.parseResponse(response, sentDate: sent) } catch { throw .handshake(error) }
            switch result {
            case .inUse(let id):
                throw .inUse(id)
            case .online(let id, let ready):
                try send(ready)
                identity = id
                startHeartbeat()
                return id
            }
        }
        throw .noHandshakeResponse
    }

    /// Turns the tester's sampling mode on or off. The tester streams at its
    /// own rate whatever the interval; the interval is sent as the original does.
    public func setSampling(enabled: Bool, intervalMs: UInt16 = 10) async throws(SessionError) {
        try await command(Packets.sampling(enabled: enabled, intervalMs: intervalMs), awaiting: .sampling)
        isSampling = enabled
        lastMeasurementNs = uptimeNanoseconds()
        stallReported = false
    }

    public func setProtocolMonitor(enabled: Bool, kind: ProtocolKind) async throws(SessionError) {
        try await command(Packets.protocolMonitor(enabled: enabled, kind: kind), awaiting: .protocolMonitor)
    }

    /// Sends `AA 04 01`. The tester then restarts as a USB disk for a firmware
    /// update, so the session ends with `.removed`.
    public func enterUpgradeMode() throws(SessionError) {
        guard identity != nil else { throw .notConnected }
        try send(Packets.upgradeMode)
    }

    /// Ends the host session (`AA 05 01` if the handshake completed), closes
    /// the device and releases the lock. Safe to call twice.
    public func close() async {
        guard !ended else { return }
        ended = true
        heartbeat?.cancel()
        if identity != nil {
            try? transport.send(Packets.disconnect)
            try? await Task.sleep(for: .milliseconds(20))
        }
        finish(.closed)
    }

    // MARK: Internals

    /// Sends `packet` until the tester answers "accept". The tester drops
    /// commands that arrive within about 0.5 s of "ready" without an answer
    /// (seen on FW V2.01), so a missing answer means "send again".
    private func command(_ packet: [UInt8], awaiting command: Command,
                         attempts: Int = 5, timeout: Duration = .milliseconds(300)) async throws(SessionError) {
        guard identity != nil else { throw .notConnected }
        for _ in 0..<attempts {
            let before = acceptCounts[command.rawValue, default: 0]
            try send(packet)
            let deadline = ContinuousClock.now + timeout
            while ContinuousClock.now < deadline && !ended {
                if acceptCounts[command.rawValue, default: 0] > before { return }
                try? await Task.sleep(for: .milliseconds(5))
            }
            guard !ended else { throw .notConnected }
        }
        throw .noAccept(command)
    }

    private func send(_ packet: [UInt8]) throws(SessionError) {
        do { try transport.send(packet) } catch { throw .transport(error) }
    }

    private func handle(_ report: HIDReport) {
        guard !ended else { return }
        let bytes = report.bytes
        guard bytes.count > 2 else { return }
        if identity == nil {
            if Handshake.isResponse(bytes) && bytes.count >= Handshake.responseLength { handshakeResponses.append(bytes) }
            return
        }
        switch bytes[2] {
        case FrameCommand.measurement:
            guard let reading = Reading(report: bytes) else { return }
            lastMeasurementNs = report.uptimeNanoseconds
            stallReported = false
            sink.yield(.reading(reading, uptimeNanoseconds: report.uptimeNanoseconds))
        case FrameCommand.protocolMessage:
            if let message = protocolMessage(fromReport: bytes) {
                sink.yield(.protocolMessage(message, uptimeNanoseconds: report.uptimeNanoseconds))
            }
        case Command.sampling.rawValue where isAccept(bytes, for: .sampling):
            acceptCounts[Command.sampling.rawValue, default: 0] += 1
            sink.yield(.accepted(.sampling))
        case Command.protocolMonitor.rawValue where isAccept(bytes, for: .protocolMonitor):
            acceptCounts[Command.protocolMonitor.rawValue, default: 0] += 1
            sink.yield(.accepted(.protocolMonitor))
        default:
            break
        }
    }

    /// Starts reading reports. Reports that arrived earlier wait in the
    /// transport's buffer and are handled first.
    private func startPump() {
        guard pump == nil else { return }
        let reports = transport.reports
        pump = Task { [weak self] in
            for await report in reports { await self?.handle(report) }
            await self?.transportEnded()
        }
    }

    private func startHeartbeat() {
        let interval = heartbeatInterval
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self else { return }
                await self.tick()
            }
        }
    }

    private func tick() {
        guard !ended else { return }
        do {
            try transport.send(Packets.heartbeat)
            writeFailures = 0
        } catch {
            writeFailures += 1
            if writeFailures >= 3 { ended = true; finish(.removed); return }
        }
        if isSampling && !stallReported && uptimeNanoseconds() - lastMeasurementNs > stallTimeoutNs {
            stallReported = true
            sink.yield(.stalled)
        }
    }

    private func transportEnded() {
        guard !ended else { return }
        ended = true
        finish(.removed)
    }

    private func finish(_ end: SessionEnd) {
        heartbeat?.cancel()
        transport.close()
        lock = nil
        sink.yield(.ended(end))
        sink.finish()
    }
}
