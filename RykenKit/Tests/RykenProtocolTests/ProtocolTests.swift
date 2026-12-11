import Foundation
import Testing
@testable import RykenProtocol

@Suite struct PacketTests {
    @Test func packetHasLengthCommandAndBigEndianCRC() {
        let p = buildPacket(.heartbeat, payload: [1])
        #expect(Array(p.prefix(4)) == [0xAA, 6, 0x06, 1])
        let crc = crc16(p.prefix(4))
        #expect(p[4] == UInt8(crc >> 8) && p[5] == UInt8(crc & 0xFF))
    }

    @Test func crcMatchesBitwiseDefinition() {
        // Reference: hand-run of init 0x11, poly 0x2507, +1 on a single 0x00 byte
        // (0x00 << 8 leaves the register at 0x11 before the shifts).
        var crc: UInt16 = 0x11
        for _ in 0..<8 { crc = crc & 0x8000 != 0 ? (crc << 1) ^ 0x2507 : crc << 1 }
        #expect(crc16([0x00]) == crc &+ 1)
        #expect(crc16([]) == 0x12)
    }

    @Test func samplingPacketCarriesIntervalBigEndian() {
        let p = Packets.sampling(enabled: true, intervalMs: 1000)
        #expect(Array(p.prefix(6)) == [0xAA, 8, 0x02, 1, 0x03, 0xE8])
    }

    @Test func reportIsPaddedTo64Bytes() {
        let r = report(from: Packets.disconnect)
        #expect(r.count == 64)
        #expect(Array(r.prefix(3)) == [0xAA, 6, 0x05])
        #expect(r[6...].allSatisfy { $0 == 0 })
    }
}

@Suite struct HandshakeTests {
    let date = HandshakeDate(bytes: [26, 12, 10, 22, 30])

    func response(status: UInt8, corruptCRC: Bool = false) -> [UInt8] {
        var r = [UInt8](repeating: 0, count: 64)
        r[0] = 0x55; r[1] = 0x1A; r[2] = 0x00; r[3] = status
        let mcu: [UInt8] = [0x00, 0xE0, 0x1B, 0x4A, 0x6A, 0x20, 0x80, 0x00, 0x07, 0xB5, 0x94, 0x0F]
        r.replaceSubrange(4..<16, with: mcu)
        r.replaceSubrange(16..<20, with: [0x25, 0x12, 0x01, 0x20])
        r[20] = 15; r[21] = 201
        var crc = crc16(Array(r[3..<20]) + date.bytes)
        if corruptCRC { crc ^= 1 }
        r[22] = UInt8(crc >> 8); r[23] = UInt8(crc & 0xFF)
        return r
    }

    @Test func onlineResponseDecodesIdentityAndBuildsReady() throws {
        let result = try Handshake.parseResponse(response(status: 0), sentDate: date)
        guard case .online(let id, let ready) = result else { Issue.record("expected online"); return }
        #expect(id == DeviceIdentity(mcuID: "00e01b4a6a20800007b5940f", serial: "25120120",
                                     hardwareVersion: "V1.5", firmwareVersion: "V2.01"))
        let r = response(status: 0)
        #expect(Array(ready.prefix(10)) == [0xAA, 12, 0xFF] + Array("ready".utf8) + [r[22], r[23]])
    }

    @Test func statusOneMeansInUseWithoutChecksum() throws {
        let result = try Handshake.parseResponse(response(status: 1, corruptCRC: true), sentDate: date)
        guard case .inUse = result else { Issue.record("expected inUse"); return }
    }

    @Test func badChecksumIsRejected() {
        #expect(throws: HandshakeError.self) { try Handshake.parseResponse(response(status: 0, corruptCRC: true), sentDate: date) }
    }

    @Test func dateBytesComeFromCalendarFields() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let d = cal.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 22, minute: 30))!
        #expect(HandshakeDate(date: d, calendar: cal).bytes == [26, 12, 10, 22, 30])
    }
}

@Suite struct FrameTests {
    func frame(_ cmd: UInt8) -> [UInt8] {
        var b = [UInt8](repeating: 0, count: 64)
        b[0] = 0x55; b[1] = 27; b[2] = cmd
        return b
    }

    func put(_ b: inout [UInt8], _ at: Int, f32 v: Float) {
        let bits = v.bitPattern
        b.replaceSubrange(at..<at + 4, with: [UInt8(bits >> 24), UInt8(bits >> 16 & 0xFF), UInt8(bits >> 8 & 0xFF), UInt8(bits & 0xFF)])
    }

    func put(_ b: inout [UInt8], _ at: Int, u16 v: UInt16) {
        b[at] = UInt8(v >> 8); b[at + 1] = UInt8(v & 0xFF)
    }

    @Test func measurementUsesOriginalLayout() throws {
        var b = frame(0x20)
        put(&b, 3, f32: 5); put(&b, 7, f32: 1.5)
        put(&b, 11, u16: 2910); put(&b, 13, u16: 2810); put(&b, 15, u16: 1640); put(&b, 17, u16: 170)
        put(&b, 19, u16: 32); put(&b, 21, u16: 875)
        let m = try #require(Reading(report: b))
        #expect(m.voltage == 5 && m.current == 1.5 && m.power == 7.5)
        #expect(abs(m.dPlus - 2.91) < 1e-6 && abs(m.dMinus - 2.81) < 1e-6)
        #expect(abs(m.cc1 - 1.64) < 1e-6 && abs(m.cc2 - 0.17) < 1e-6)
        #expect(m.temperature == 32)
        #expect(abs(m.phoneBattery - 87.5) < 1e-4)
    }

    @Test func temperatureSentinelMeansNoReading() throws {
        var b = frame(0x20)
        put(&b, 19, u16: noTemperatureRaw)
        #expect(try #require(Reading(report: b)).temperature == nil)
    }

    @Test func protocolMessageDropsHeaderAndCRC() {
        var b = frame(0x30)
        b[1] = 10
        b.replaceSubrange(3..<8, with: [0x10, 0x20, 0x30, 0x40, 0x50])
        #expect(protocolMessage(fromReport: b) == [0x10, 0x20, 0x30, 0x40, 0x50])
    }

    @Test func rejectsWrongCommandAndBadLength() {
        #expect(Reading(report: frame(0x00)) == nil)
        var p = frame(0x30)
        p[1] = 4
        #expect(protocolMessage(fromReport: p) == nil)
        #expect(Reading(report: Array(frame(0x20).prefix(22))) == nil)
    }

    @Test func acceptReplyIsRecognised() {
        var b = frame(0x02)
        b.replaceSubrange(3..<9, with: Array("accept".utf8))
        #expect(isAccept(b, for: .sampling))
        #expect(!isAccept(b, for: .protocolMonitor))
    }
}
