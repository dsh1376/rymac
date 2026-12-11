import Foundation

/// The five date bytes the host sends in the handshake: yy, MM, dd, HH, mm.
public struct HandshakeDate: Sendable, Equatable {
    public let bytes: [UInt8]

    public init(bytes: [UInt8]) {
        precondition(bytes.count == 5, "handshake date needs 5 bytes, got \(bytes.count)")
        self.bytes = bytes
    }

    public init(date: Date, calendar: Calendar = .current) {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        self.init(bytes: [
            UInt8((c.year ?? 0) % 100), UInt8(c.month ?? 0), UInt8(c.day ?? 0),
            UInt8(c.hour ?? 0), UInt8(c.minute ?? 0),
        ])
    }
}

/// Identity the tester reports in its handshake response.
public struct DeviceIdentity: Sendable, Equatable {
    public let mcuID: String
    /// Product serial, for example `25120120`. Not the USB serial number.
    public let serial: String
    public let hardwareVersion: String
    public let firmwareVersion: String
}

public enum HandshakeResult: Sendable, Equatable {
    /// The device accepted this host. Send `ready` next.
    case online(DeviceIdentity, ready: [UInt8])
    /// Another host session owns the device (status 1).
    case inUse(DeviceIdentity)
}

public enum HandshakeError: Error, Equatable, CustomStringConvertible {
    case badHeader(UInt8)
    case tooShort(Int)
    case checksumMismatch(expected: UInt16, got: UInt16)

    public var description: String {
        switch self {
        case .badHeader(let h): String(format: "handshake response has header 0x%02X", h)
        case .tooShort(let n): "handshake response is \(n) bytes, needs 24"
        case .checksumMismatch(let e, let g): String(format: "handshake checksum 0x%04X, expected 0x%04X", g, e)
        }
    }
}

public enum Handshake {
    /// Minimum response length: header, len, cmd, status, MCU(12), SN(4), HW, FW, CRC(2).
    public static let responseLength = 24

    public static func request(_ date: HandshakeDate) -> [UInt8] {
        buildPacket(.handshake, payload: date.bytes)
    }

    /// True when `report` is the device's answer to a handshake.
    public static func isResponse(_ report: [UInt8]) -> Bool {
        report.count > 2 && report[2] == Command.handshake.rawValue
    }

    /// Decodes the handshake answer. The checksum covers status, MCU ID, SN and
    /// the five date bytes the host sent; it is checked only when status is 0.
    public static func parseResponse(_ report: [UInt8], sentDate: HandshakeDate) throws(HandshakeError) -> HandshakeResult {
        guard report.count >= responseLength else { throw .tooShort(report.count) }
        guard report[0] == deviceHeader || report[0] == hostHeader else { throw .badHeader(report[0]) }
        let status = report[3]
        let hw = report[20]
        let fw = report[21]
        let identity = DeviceIdentity(
            mcuID: hex(report[4..<16]),
            serial: hex(report[16..<20]),
            hardwareVersion: "V\(hw / 10).\(hw % 10)",
            firmwareVersion: String(format: "V%d.%02d", fw / 100, fw % 100)
        )
        if status == 1 { return .inUse(identity) }
        let expected = crc16(Array(report[3..<20]) + sentDate.bytes)
        let got = UInt16(report[22]) << 8 | UInt16(report[23])
        guard expected == got else { throw .checksumMismatch(expected: expected, got: got) }
        let ready = buildPacket(.ready, payload: Array("ready".utf8) + [UInt8(expected >> 8), UInt8(expected & 0xFF)])
        return .online(identity, ready: ready)
    }

    private static func hex(_ bytes: ArraySlice<UInt8>) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }
}
