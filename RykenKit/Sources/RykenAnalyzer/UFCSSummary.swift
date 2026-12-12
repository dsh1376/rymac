extension UFCS {
    /// Output modes the source offers and the mode the sink last requested.
    /// Feed every message in order with `apply(_:)`.
    public struct Summary: Sendable, Equatable {
        public struct Request: Sendable, Equatable {
            public var modeNumber: UInt8
            /// Volts and amps.
            public var voltage: Double
            public var current: Double
            /// Watts requested by the sink.
            public var requestedPower: Double { voltage * current }
        }

        public private(set) var outputModes: [OutputMode] = []
        public private(set) var request: Request?

        public init() {}

        public mutating func apply(_ m: Message) {
            switch m.detail {
            case .outputCapabilities(let modes)?:
                outputModes = modes
                request = nil
            case .request(let mode, let v, let i, _)?:
                request = Request(modeNumber: mode, voltage: Double(v) / 100, current: Double(i) / 100)
            default:
                break
            }
        }

        /// Largest power any mode offers, in watts.
        public var maxPower: Double { outputModes.map { $0.maxVolts * $0.maxAmps }.max() ?? 0 }
    }
}

extension UFCS.OutputMode {
    public var minVolts: Double { Double(minVoltage) * (voltageStep == 1 ? 20 : 10) / 1000 }
    public var maxVolts: Double { Double(maxVoltage) * (voltageStep == 1 ? 20 : 10) / 1000 }
    public var minAmps: Double { Double(minCurrent) / 100 }
    public var maxAmps: Double { Double(maxCurrent) / 100 }
}
