/// Packet framing for the RK-X3 HID protocol.
///
/// A packet is `[header, length, command, payload..., crc_hi, crc_lo]`, where
/// `length = payload.count + 5`. The host sends header `0xAA`; the tester
/// answers with `0xAA` (older firmware) or `0x55`.

/// Header byte of host-to-device packets.
public let hostHeader: UInt8 = 0xAA
/// Header byte of device-to-host packets.
public let deviceHeader: UInt8 = 0x55
/// Size of one HID report in both directions, without a report ID.
public let reportLength = 64

/// CRC-16 used by the tester: initial value 0x11, polynomial 0x2507, MSB
/// first, plus one at the end. Matches the Windows host and `hid.rs`.
public func crc16(_ bytes: some Sequence<UInt8>) -> UInt16 {
    var crc: UInt16 = 0x11
    for byte in bytes {
        crc ^= UInt16(byte) << 8
        for _ in 0..<8 {
            crc = crc & 0x8000 != 0 ? (crc << 1) ^ 0x2507 : crc << 1
        }
    }
    return crc &+ 1
}

/// Host commands. Raw values are the command byte.
public enum Command: UInt8, Sendable {
    case handshake = 0x00
    case sampling = 0x02
    case protocolMonitor = 0x03
    case upgradeMode = 0x04
    case disconnect = 0x05
    case heartbeat = 0x06
    case ready = 0xFF
}

/// Builds one framed packet with its CRC.
public func buildPacket(header: UInt8 = hostHeader, command: UInt8, payload: [UInt8]) -> [UInt8] {
    precondition(payload.count + 5 <= reportLength, "payload too long: \(payload.count) bytes")
    var packet: [UInt8] = [header, UInt8(payload.count + 5), command]
    packet += payload
    let crc = crc16(packet)
    packet.append(UInt8(crc >> 8))
    packet.append(UInt8(crc & 0xFF))
    return packet
}

public func buildPacket(_ command: Command, payload: [UInt8]) -> [UInt8] {
    buildPacket(command: command.rawValue, payload: payload)
}

/// Pads a packet with zeros to one full report.
public func report(from packet: [UInt8]) -> [UInt8] {
    precondition(packet.count <= reportLength, "packet longer than one report: \(packet.count)")
    return packet + [UInt8](repeating: 0, count: reportLength - packet.count)
}

/// Protocol families the tester can monitor.
public enum ProtocolKind: UInt8, Sendable, CaseIterable {
    case pd = 0
    case ufcs = 1
}

/// Ready-made host packets.
public enum Packets {
    public static let heartbeat = buildPacket(.heartbeat, payload: [1])
    public static let disconnect = buildPacket(.disconnect, payload: [1])
    public static let upgradeMode = buildPacket(.upgradeMode, payload: [1])

    /// Turns streaming of 0x20 measurement frames on or off.
    public static func sampling(enabled: Bool, intervalMs: UInt16) -> [UInt8] {
        buildPacket(.sampling, payload: [enabled ? 1 : 0, UInt8(intervalMs >> 8), UInt8(intervalMs & 0xFF)])
    }

    /// Turns streaming of 0x30 protocol frames on or off.
    public static func protocolMonitor(enabled: Bool, kind: ProtocolKind) -> [UInt8] {
        buildPacket(.protocolMonitor, payload: [enabled ? 1 : 0, kind.rawValue])
    }
}
