import RykenProtocol

/// One captured PD or UFCS message with the bus state at that moment.
public struct ProtocolMessage: Sendable, Equatable {
    public var bytes: [UInt8]
    public var time: String
    public var voltage: Float
    public var current: Float

    public init(bytes: [UInt8], time: String, voltage: Float = 0, current: Float = 0) {
        self.bytes = bytes
        self.time = time
        self.voltage = voltage
        self.current = current
    }
}

/// Bus readings sampled while monitoring a protocol (the file's
/// `protocolRegularData`).
public struct BusSample: Sendable, Equatable {
    public var voltage: Float
    public var current: Float
    public var cc1: Float
    public var cc2: Float
    public var dPlus: Float
    public var dMinus: Float
    public var time: String

    public init(voltage: Float, current: Float, cc1: Float, cc2: Float, dPlus: Float, dMinus: Float, time: String) {
        self.voltage = voltage
        self.current = current
        self.cc1 = cc1
        self.cc2 = cc2
        self.dPlus = dPlus
        self.dMinus = dMinus
        self.time = time
    }
}

/// A protocol capture, as stored in `.rpd` (PD) and `.rud` (UFCS) files.
public struct ProtocolLog: Sendable, Equatable {
    public var kind: ProtocolKind
    public var messages: [ProtocolMessage]
    public var bus: [BusSample]

    public init(kind: ProtocolKind, messages: [ProtocolMessage] = [], bus: [BusSample] = []) {
        self.kind = kind
        self.messages = messages
        self.bus = bus
    }

    public var maxVoltage: Float { bus.map(\.voltage).max() ?? 0 }
    public var maxCurrent: Float { bus.map(\.current).max() ?? 0 }
}
