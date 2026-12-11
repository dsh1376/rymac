/// Frames the tester streams after `ready`.
///
/// Reading frame (command 0x20), big endian, offsets from the original
/// parser at `app.exe` 0x14016c4d0 and the `RegularData` serializer at
/// 0x14011d120:
///
/// ```
/// 3   f32  VBUS (V)
/// 7   f32  IBUS (A)
/// 11  u16  D+ (mV)
/// 13  u16  D- (mV)
/// 15  u16  CC1 (mV)
/// 17  u16  CC2 (mV)
/// 19  u16  temperature (°C, 10000 = no reading)
/// 21  u16  phone battery (0.1 %)
/// ```
public enum FrameCommand {
    public static let measurement: UInt8 = 0x20
    public static let protocolMessage: UInt8 = 0x30
}

/// Raw temperature value meaning "no reading".
public let noTemperatureRaw: UInt16 = 10_000

public struct Reading: Sendable, Equatable {
    public var voltage: Float
    public var current: Float
    public var dPlus: Float
    public var dMinus: Float
    public var cc1: Float
    public var cc2: Float
    /// Degrees Celsius, or nil when the tester has no reading.
    public var temperature: UInt16?
    /// Phone battery level in percent.
    public var phoneBattery: Float

    public var power: Float { voltage * current }

    public init(voltage: Float, current: Float, dPlus: Float, dMinus: Float, cc1: Float, cc2: Float,
                temperature: UInt16?, phoneBattery: Float) {
        self.voltage = voltage
        self.current = current
        self.dPlus = dPlus
        self.dMinus = dMinus
        self.cc1 = cc1
        self.cc2 = cc2
        self.temperature = temperature
        self.phoneBattery = phoneBattery
    }

    /// Minimum report length that holds all fields.
    public static let minimumLength = 23

    /// Decodes a 0x20 report. Returns nil for other commands or short reports.
    public init?(report: some RandomAccessCollection<UInt8>) {
        let b = Array(report)
        guard b.count >= Self.minimumLength, b[2] == FrameCommand.measurement else { return nil }
        func u16(_ at: Int) -> UInt16 { UInt16(b[at]) << 8 | UInt16(b[at + 1]) }
        func f32(_ at: Int) -> Float {
            Float(bitPattern: UInt32(b[at]) << 24 | UInt32(b[at + 1]) << 16 | UInt32(b[at + 2]) << 8 | UInt32(b[at + 3]))
        }
        let rawTemperature = u16(19)
        self.init(
            voltage: f32(3), current: f32(7),
            dPlus: Float(u16(11)) / 1000, dMinus: Float(u16(13)) / 1000,
            cc1: Float(u16(15)) / 1000, cc2: Float(u16(17)) / 1000,
            temperature: rawTemperature == noTemperatureRaw ? nil : rawTemperature,
            phoneBattery: Float(u16(21)) / 10
        )
    }
}

/// Raw PD or UFCS message carried by a 0x30 report: bytes `[3, length - 2)`.
public func protocolMessage(fromReport report: some RandomAccessCollection<UInt8>) -> [UInt8]? {
    let b = Array(report)
    guard b.count >= 5, b[2] == FrameCommand.protocolMessage else { return nil }
    let total = Int(b[1])
    guard total >= 5, total <= b.count else { return nil }
    return Array(b[3..<(total - 2)])
}

/// True when `report` acknowledges a sampling or monitor command (`"accept"`).
public func isAccept(_ report: [UInt8], for command: Command) -> Bool {
    guard report.count >= 9, report[2] == command.rawValue else { return false }
    return Array(report[3..<9]) == Array("accept".utf8)
}
