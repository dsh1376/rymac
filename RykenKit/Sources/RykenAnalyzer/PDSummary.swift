extension PD {
    /// What a PD capture shows about the source and the power contract.
    /// Feed every message in order with `apply(_:)`; each call is O(1).
    public struct Summary: Sendable, Equatable {
        public enum ContractState: Sendable, Equatable { case requested, accepted, ready, rejected, waiting }

        public struct Contract: Sendable, Equatable {
            public var request: RequestDataObject
            /// True for EPR_Request: `index` then refers to `eprSourceCapabilities`.
            public var epr: Bool
            /// Zero-based index of the requested PDO in its capabilities list.
            public var index: Int
            public var pdo: PowerDataObject?
            public var state: ContractState

            /// Operating watts requested by the sink. A variable supply only specifies a voltage range.
            public var requestedPower: Double? {
                guard let pdo, !Summary.isEmptySlot(pdo) else { return nil }
                return switch pdo {
                case .fixed(let f): f.voltage * request.operatingCurrent
                case .battery: request.batteryOperatingPower
                case .pps: request.ppsOutputVoltage * request.ppsOperatingCurrent
                case .sprAVS, .eprAVS: request.avsOutputVoltage * request.avsOperatingCurrent
                case .variable, .reservedAPDO: nil
                }
            }
        }

        /// Latest Source_Capabilities from the source.
        public private(set) var sourceCapabilities: [PowerDataObject] = []
        /// Latest EPR_Source_Capabilities. Empty SPR slots stay in place so indices match the request positions.
        public private(set) var eprSourceCapabilities: [PowerDataObject] = []
        /// Latest Sink_Capabilities from the sink.
        public private(set) var sinkCapabilities: [PowerDataObject] = []
        /// Spec revision field of the source's last capabilities message: 0 = 1.0, 1 = 2.0, 2 = 3.x.
        public private(set) var sourceRevision: UInt8?
        public private(set) var contract: Contract?
        private var eprBytes: [UInt8] = []
        private var eprSize = 0

        public init() {}

        public mutating func apply(_ m: Message) {
            guard m.sopType == 0 else { return } // cable messages do not change the contract
            let fromSource = m.header.portPowerRole == 1
            switch m.name {
            case "Source_Capabilities" where fromSource:
                eprBytes = []
                sourceCapabilities = m.capabilities ?? []
                sourceRevision = m.header.specRevision
                contract = nil
            case "EPR_Source_Capabilities" where fromSource:
                applyEPRChunk(m)
            case "Sink_Capabilities" where !fromSource:
                sinkCapabilities = m.capabilities ?? []
            case "Request" where !fromSource:
                guard let rdo = m.request else { return }
                let index = rdo.position - 1
                let pdo = sourceCapabilities.indices.contains(index) ? sourceCapabilities[index] : nil
                contract = Contract(request: rdo, epr: false, index: index, pdo: pdo, state: .requested)
            case "EPR_Request" where !fromSource:
                guard let rdo = m.request else { return }
                let index = rdo.position - 1
                let listed = eprSourceCapabilities.indices.contains(index) ? eprSourceCapabilities[index] : nil
                contract = Contract(request: rdo, epr: true, index: index, pdo: m.copyOfPDO ?? listed, state: .requested)
            case "Accept" where fromSource: setState(.accepted, from: [.requested])
            case "PS_RDY" where fromSource: setState(.ready, from: [.accepted])
            case "Reject" where fromSource: setState(.rejected, from: [.requested])
            case "Wait" where fromSource: setState(.waiting, from: [.requested])
            case "Soft_Reset":
                eprBytes = []
                contract = nil
            default: break
            }
        }

        private mutating func applyEPRChunk(_ m: Message) {
            guard let ext = m.extendedHeader, ext.chunked, !ext.requestChunk, let data = m.extendedData else { return }
            // A 26-byte chunk splits PDO 7. Publish only complete sets so a capture
            // that starts mid-transfer cannot shift the advertised PDO positions.
            let offset = Int(ext.chunkNumber) * 26
            if offset == 0 {
                eprBytes = []
                eprSize = Int(ext.dataSize)
            }
            guard eprSize == Int(ext.dataSize), eprSize.isMultiple(of: 4),
                  offset == eprBytes.count, offset < eprSize else { return }
            let length = min(26, eprSize - offset)
            guard data.count >= 2 + length else { return }
            eprBytes += data.dropFirst(2).prefix(length)
            guard eprBytes.count == eprSize else { return }
            eprSourceCapabilities = stride(from: 0, to: eprSize, by: 4).map { i in
                PowerDataObject(UInt32(eprBytes[i]) | UInt32(eprBytes[i + 1]) << 8 | UInt32(eprBytes[i + 2]) << 16
                                | UInt32(eprBytes[i + 3]) << 24)
            }
            sourceRevision = m.header.specRevision
            eprBytes = []
        }

        private mutating func setState(_ state: ContractState, from allowed: [ContractState]) {
            if let c = contract, allowed.contains(c.state) { contract?.state = state }
        }

        /// The source's flags live in the first fixed PDO; the same bits are reserved in the others.
        public var sourceFlags: PowerDataObject.Fixed? {
            if case .fixed(let f)? = sourceCapabilities.first { f } else { nil }
        }

        public var eprCapable: Bool { sourceFlags?.eprCapable == true || !eprSourceCapabilities.isEmpty }
        public var hasPPS: Bool { allSource.contains { if case .pps = $0 { true } else { false } } }
        public var hasSPRAVS: Bool { allSource.contains { if case .sprAVS = $0 { true } else { false } } }
        public var hasEPRAVS: Bool { allSource.contains { if case .eprAVS = $0 { true } else { false } } }

        /// Largest power any source PDO offers, in watts.
        public var maxPower: Double { allSource.compactMap(Self.power).max() ?? 0 }

        private var allSource: [PowerDataObject] { sourceCapabilities + eprSourceCapabilities }

        /// Power a PDO offers, in watts; nil when it states none.
        public static func power(_ p: PowerDataObject) -> Double? {
            switch p {
            case .fixed(let f): f.voltage * f.maxCurrent
            case .variable(_, let hi, let i), .pps(_, let hi, let i, _): hi * i
            case .battery(_, _, let w): w
            case .sprAVS(let a15, let a20, _): max(15 * a15, 20 * a20)
            case .eprAVS(_, _, let pdp, _): Double(pdp)
            case .reservedAPDO: nil
            }
        }

        /// An unused slot in EPR_Source_Capabilities (all bits zero).
        public static func isEmptySlot(_ p: PowerDataObject) -> Bool {
            if case .fixed(let f) = p { f.voltage == 0 && f.maxCurrent == 0 } else { false }
        }
    }
}
