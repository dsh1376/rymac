import Foundation
import os
import Testing
import RykenProtocol
@testable import RykenDevice

final class FakeTransport: TesterTransport, @unchecked Sendable {
    let info = TesterInfo(usbSerial: "FAKE0001", product: "RK-X3", registryID: 1, usbLocationID: nil)
    let reports: AsyncStream<HIDReport>
    private let input: AsyncStream<HIDReport>.Continuation
    private let state = OSAllocatedUnfairLock(initialState: (sent: [[UInt8]](), closed: false, failWrites: false))
    /// Called for every packet sent; may feed answers.
    var onSend: (@Sendable ([UInt8], FakeTransport) -> Void)?

    init() { (reports, input) = AsyncStream.makeStream(of: HIDReport.self) }

    var sent: [[UInt8]] { state.withLock { $0.sent } }
    var closed: Bool { state.withLock { $0.closed } }
    func failWrites() { state.withLock { $0.failWrites = true } }

    func send(_ packet: [UInt8]) throws(TransportError) {
        let fail = state.withLock { s in
            if !s.failWrites { s.sent.append(packet) }
            return s.failWrites || s.closed
        }
        if fail { throw .writeFailed(0) }
        onSend?(packet, self)
    }

    func feed(_ bytes: [UInt8]) { input.yield(HIDReport(bytes: bytes, uptimeNanoseconds: uptimeNanoseconds())) }
    func unplug() { input.finish() }
    func close() { state.withLock { $0.closed = true }; input.finish() }
}

let handshakeDate = Date(timeIntervalSince1970: 1_797_000_000)

func handshakeResponse(status: UInt8) -> [UInt8] {
    var r = [UInt8](repeating: 0, count: 64)
    r[0] = 0x55; r[1] = 0x1A; r[2] = 0x00; r[3] = status
    r.replaceSubrange(4..<16, with: [0x00, 0xE0, 0x1B, 0x4A, 0x6A, 0x20, 0x80, 0x00, 0x07, 0xB5, 0x94, 0x0F])
    r.replaceSubrange(16..<20, with: [0x25, 0x12, 0x01, 0x20])
    r[20] = 15; r[21] = 201
    let crc = crc16(Array(r[3..<20]) + HandshakeDate(date: handshakeDate).bytes)
    r[22] = UInt8(crc >> 8); r[23] = UInt8(crc & 0xFF)
    return r
}

func measurementFrame(voltage: Float) -> [UInt8] {
    var r = [UInt8](repeating: 0, count: 64)
    r[0] = 0x55; r[1] = 28; r[2] = 0x20
    withUnsafeBytes(of: voltage.bitPattern.bigEndian) { r.replaceSubrange(3..<7, with: $0) }
    r[19] = 0x27; r[20] = 0x10 // no temperature
    return r
}

func acceptFrame(_ command: Command) -> [UInt8] {
    report(from: buildPacket(header: deviceHeader, command: command.rawValue, payload: Array("accept".utf8)))
}

/// A transport whose tester answers the handshake with `status` and accepts
/// commands after ignoring the first `dropCommands` of them.
func answeringTransport(status: UInt8 = 0, dropCommands: Int = 0) -> FakeTransport {
    let t = FakeTransport()
    let dropped = OSAllocatedUnfairLock(initialState: 0)
    t.onSend = { packet, t in
        guard packet.count > 2 else { return }
        switch packet[2] {
        case Command.handshake.rawValue: t.feed(handshakeResponse(status: status))
        case Command.sampling.rawValue, Command.protocolMonitor.rawValue:
            let drop = dropped.withLock { n in defer { n += 1 }; return n < dropCommands }
            if !drop { t.feed(acceptFrame(Command(rawValue: packet[2])!)) }
        default: break
        }
    }
    return t
}

func collect(_ s: DeviceSession, until stop: @escaping @Sendable (DeviceEvent) -> Bool) async -> [DeviceEvent] {
    var out: [DeviceEvent] = []
    for await e in s.events {
        out.append(e)
        if stop(e) { break }
    }
    return out
}

@Suite struct DeviceSessionTests {
    @Test func handshakeSendsReadyAndHeartbeat() async throws {
        let t = answeringTransport()
        let s = DeviceSession(transport: t, lock: nil, heartbeatInterval: .milliseconds(20))
        let id = try await s.connect(date: handshakeDate)
        #expect(id.serial == "25120120")
        #expect(id.firmwareVersion == "V2.01")
        // Wait for two heartbeats with a deadline, not a fixed sleep: a loaded CI runner can delay them.
        let heartbeats = { t.sent.filter { $0[2] == Command.heartbeat.rawValue }.count }
        let deadline = ContinuousClock.now + .seconds(2)
        while heartbeats() < 2, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        let commands = t.sent.map { $0[2] }
        #expect(Array(commands.prefix(2)) == [Command.handshake.rawValue, Command.ready.rawValue])
        #expect(commands.filter { $0 == Command.heartbeat.rawValue }.count >= 2)
        await s.close()
    }

    @Test func closeSendsDisconnectAndEnds() async throws {
        let t = answeringTransport()
        let s = DeviceSession(transport: t, lock: nil)
        try await s.connect(date: handshakeDate)
        await s.close()
        #expect(t.sent.last == Packets.disconnect)
        #expect(t.closed)
        let events = await collect(s) { if case .ended = $0 { true } else { false } }
        guard case .ended(.closed)? = events.last else { Issue.record("events \(events)"); return }
        await s.close() // second call is a no-op
        #expect(t.sent.filter { $0 == Packets.disconnect }.count == 1)
    }

    @Test func inUseThrowsAndCloseSkipsDisconnect() async {
        let t = answeringTransport(status: 1)
        let s = DeviceSession(transport: t, lock: nil)
        await #expect(throws: SessionError.self) { try await s.connect(date: handshakeDate) }
        await s.close()
        #expect(!t.sent.contains(Packets.disconnect))
    }

    @Test func noResponseRetriesThenFails() async {
        let t = FakeTransport()
        let s = DeviceSession(transport: t, lock: nil)
        await #expect(throws: SessionError.noHandshakeResponse) {
            try await s.connect(date: handshakeDate, attempts: 2, timeout: .milliseconds(30))
        }
        #expect(t.sent.count == 2)
        await s.close()
    }

    @Test func readingsAreDeliveredAfterConnect() async throws {
        let t = answeringTransport()
        let s = DeviceSession(transport: t, lock: nil)
        t.feed(measurementFrame(voltage: 9)) // before the handshake: ignored
        try await s.connect(date: handshakeDate)
        t.feed(measurementFrame(voltage: 5))
        let events = await collect(s) { if case .reading = $0 { true } else { false } }
        guard case .reading(let r, _)? = events.last else { Issue.record("events \(events)"); return }
        #expect(r.voltage == 5)
        #expect(r.temperature == nil)
        await s.close()
    }

    @Test func nonFiniteReadingsAreDropped() async throws {
        let t = answeringTransport()
        let s = DeviceSession(transport: t, lock: nil)
        try await s.connect(date: handshakeDate)
        t.feed(measurementFrame(voltage: .nan))
        t.feed(measurementFrame(voltage: .infinity))
        t.feed(measurementFrame(voltage: 5))
        let events = await collect(s) { if case .reading = $0 { true } else { false } }
        let voltages = events.compactMap { if case .reading(let r, _) = $0 { r.voltage } else { nil } }
        #expect(voltages == [5])
        await s.close()
    }

    @Test func unplugEndsWithRemoved() async throws {
        let t = answeringTransport()
        let s = DeviceSession(transport: t, lock: nil)
        try await s.connect(date: handshakeDate)
        t.unplug()
        let events = await collect(s) { if case .ended = $0 { true } else { false } }
        guard case .ended(.removed)? = events.last else { Issue.record("events \(events)"); return }
        await #expect(throws: SessionError.notConnected) { try await s.connect(date: handshakeDate) }
    }

    @Test func stallIsReportedOnceWhileSampling() async throws {
        let t = answeringTransport()
        let s = DeviceSession(transport: t, lock: nil, heartbeatInterval: .milliseconds(10), stallTimeout: .milliseconds(30))
        try await s.connect(date: handshakeDate)
        try await s.setSampling(enabled: true)
        try await Task.sleep(for: .milliseconds(120))
        await s.close()
        var stalls = 0
        for await e in s.events { if case .stalled = e { stalls += 1 } }
        #expect(stalls == 1)
    }

    @Test func commandIsResentUntilAccepted() async throws {
        let t = answeringTransport(dropCommands: 2)
        let s = DeviceSession(transport: t, lock: nil)
        try await s.connect(date: handshakeDate)
        try await s.setSampling(enabled: true, intervalMs: 100)
        #expect(t.sent.filter { $0[2] == Command.sampling.rawValue }.count == 3)
        #expect(await s.isSampling)
        await s.close()
    }

    @Test func commandWithoutAcceptFails() async throws {
        let t = answeringTransport(dropCommands: .max)
        let s = DeviceSession(transport: t, lock: nil)
        try await s.connect(date: handshakeDate)
        await #expect(throws: SessionError.noAccept(.protocolMonitor)) {
            try await s.setProtocolMonitor(enabled: true, kind: .pd)
        }
        #expect(await !s.isSampling)
        await s.close()
    }

    @Test func repeatedWriteFailuresEndSession() async throws {
        let t = answeringTransport()
        let s = DeviceSession(transport: t, lock: nil, heartbeatInterval: .milliseconds(10))
        try await s.connect(date: handshakeDate)
        t.failWrites()
        let events = await collect(s) { if case .ended = $0 { true } else { false } }
        guard case .ended(.removed)? = events.last else { Issue.record("events \(events)"); return }
    }
}
