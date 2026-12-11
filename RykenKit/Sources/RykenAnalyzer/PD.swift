/// USB Power Delivery message decoder, ported from the original frontend
/// (`work/js/app.pretty.js` 55639–55971: `Gz`, `Vde`, `Fde`, `gm`, `aU`)
/// and its table notes (`PDView.buildNote`, 111291–111470).
///
/// Input is the tester's raw 0x30 payload: one SOP byte (`0xE0` SOP,
/// `0xC0` SOP'), a little-endian 16-bit header, data objects, then a 32-bit CRC.
public enum PD {
    public static let controlNames: [UInt8: String] = [
        1: "GoodCRC", 2: "GotoMin", 3: "Accept", 4: "Reject", 5: "Ping", 6: "PS_RDY", 7: "Get_Source_Cap",
        8: "Get_Sink_Cap", 9: "DR_Swap", 10: "PR_Swap", 11: "VCONN_Swap", 12: "Wait", 13: "Soft_Reset",
        14: "Data_Reset", 15: "Data_Reset_Complete", 16: "Not_Supported", 17: "Get_Source_Cap_Extended",
        18: "Get_Status", 19: "FR_Swap", 20: "Get_PPS_Status", 21: "Get_Country_Codes",
        22: "Get_Sink_Cap_Extended", 23: "Get_Source_Info", 24: "Get_Revision",
    ]
    public static let dataNames: [UInt8: String] = [
        1: "Source_Capabilities", 2: "Request", 3: "BIST", 4: "Sink_Capabilities", 5: "Battery_Status",
        6: "Alert", 7: "Get_Country_Info", 8: "Enter_USB", 9: "EPR_Request", 10: "EPR_Mode",
        11: "Source_Info", 12: "Revision", 15: "Vendor_Defined",
    ]
    public static let extendedNames: [UInt8: String] = [
        1: "Source_Capabilities_Extended", 2: "Status", 3: "Get_Battery_Cap", 4: "Get_Battery_Status",
        5: "Battery_Capabilities", 6: "Get_Manufacturer_Info", 7: "Manufacturer_Info", 8: "Security_Request",
        9: "Security_Response", 10: "Firmware_Update_Request", 11: "Firmware_Update_Response",
        12: "PPS_Status", 13: "Country_Info", 14: "Country_Codes", 15: "Sink_Capabilities_Extended",
        16: "Extended_Control", 17: "EPR_Source_Capabilities", 18: "EPR_Sink_Capabilities",
        30: "Vendor_Defined_Extended",
    ]

    public struct Header: Sendable, Equatable {
        public var messageType: UInt8
        public var portDataRole: UInt8
        public var specRevision: UInt8
        /// 1 = source.
        public var portPowerRole: UInt8
        public var messageID: UInt8
        public var dataObjectCount: UInt8
        public var extended: Bool

        init(_ h: UInt16) {
            messageType = UInt8(h & 31)
            portDataRole = UInt8(h >> 5 & 1)
            specRevision = UInt8(h >> 6 & 3)
            portPowerRole = UInt8(h >> 8 & 1)
            messageID = UInt8(h >> 9 & 7)
            dataObjectCount = UInt8(h >> 12 & 7)
            extended = h >> 15 & 1 == 1
        }
    }

    public struct ExtendedHeader: Sendable, Equatable {
        public var chunked: Bool
        public var chunkNumber: UInt8
        public var requestChunk: Bool
        public var reserved: UInt8
        public var dataSize: UInt16

        init(_ h: UInt16) {
            chunked = h >> 15 & 1 == 1
            chunkNumber = UInt8(h >> 11 & 15)
            requestChunk = h >> 10 & 1 == 1
            reserved = UInt8(h >> 9 & 1)
            dataSize = h & 511
        }
    }

    /// Power data object (source or sink capability).
    public enum PowerDataObject: Sendable, Equatable {
        case fixed(Fixed)
        case variable(minVoltage: Double, maxVoltage: Double, maxCurrent: Double)
        case battery(minVoltage: Double, maxVoltage: Double, maxPower: Double)
        case pps(minVoltage: Double, maxVoltage: Double, maxCurrent: Double, powerLimited: Bool)
        /// SPR adjustable voltage supply: 9–15 V and 15–20 V ranges.
        case sprAVS(maxCurrent15V: Double, maxCurrent20V: Double, peakCurrent: UInt8)
        case eprAVS(minVoltage: Double, maxVoltage: Double, pdpWatts: UInt8, peakCurrent: UInt8)
        case reservedAPDO

        public struct Fixed: Sendable, Equatable {
            public var voltage: Double
            public var maxCurrent: Double
            public var dualRolePower, usbSuspendSupported, unconstrainedPower, usbCommunicationsCapable: Bool
            public var dualRoleData, unchunkedExtendedMessages, eprCapable: Bool
            public var peakCurrent: UInt8
        }

        /// Name used in the table: Fixed, Variable, Battery, PPS, AVS or APDO.
        public var supplyType: String {
            switch self {
            case .fixed: "Fixed"
            case .variable: "Variable"
            case .battery: "Battery"
            case .pps: "PPS"
            case .sprAVS, .eprAVS: "AVS"
            case .reservedAPDO: "APDO"
            }
        }

        public init(_ raw: UInt32) {
            switch raw >> 30 & 3 {
            case 0:
                self = .fixed(Fixed(
                    voltage: Double(raw >> 10 & 1023) * 50 / 1000, maxCurrent: Double(raw & 1023) * 10 / 1000,
                    dualRolePower: raw >> 29 & 1 == 1, usbSuspendSupported: raw >> 28 & 1 == 1,
                    unconstrainedPower: raw >> 27 & 1 == 1, usbCommunicationsCapable: raw >> 26 & 1 == 1,
                    dualRoleData: raw >> 25 & 1 == 1, unchunkedExtendedMessages: raw >> 24 & 1 == 1,
                    eprCapable: raw >> 23 & 1 == 1, peakCurrent: UInt8(raw >> 20 & 3)))
            case 2:
                self = .variable(minVoltage: Double(raw >> 10 & 1023) * 50 / 1000,
                                 maxVoltage: Double(raw >> 20 & 1023) * 50 / 1000,
                                 maxCurrent: Double(raw & 1023) * 10 / 1000)
            case 1:
                self = .battery(minVoltage: Double(raw >> 10 & 1023) * 50 / 1000,
                                maxVoltage: Double(raw >> 20 & 1023) * 50 / 1000,
                                maxPower: Double(raw & 1023) * 250 / 1000)
            default:
                switch raw >> 28 & 3 {
                case 0:
                    self = .pps(minVoltage: Double(raw >> 8 & 255) * 100 / 1000, maxVoltage: Double(raw >> 17 & 255) * 100 / 1000,
                                maxCurrent: Double(raw & 127) * 50 / 1000, powerLimited: raw >> 27 & 1 == 1)
                case 1:
                    self = .eprAVS(minVoltage: Double(raw >> 8 & 255) * 100 / 1000, maxVoltage: Double(raw >> 17 & 511) * 100 / 1000,
                                   pdpWatts: UInt8(raw & 255), peakCurrent: UInt8(raw >> 26 & 3))
                case 2:
                    self = .sprAVS(maxCurrent15V: Double(raw >> 10 & 1023) * 10 / 1000,
                                   maxCurrent20V: Double(raw & 1023) * 10 / 1000, peakCurrent: UInt8(raw >> 26 & 3))
                default:
                    self = .reservedAPDO
                }
            }
        }
    }

    /// Request data object, decoded in every interpretation; the matching
    /// one depends on the PDO at `position`.
    public struct RequestDataObject: Sendable, Equatable {
        public var raw: UInt32
        public var position: Int { Int(raw >> 28 & 15) }
        public var giveBack: Bool { raw >> 27 & 1 == 1 }
        public var capabilityMismatch: Bool { raw >> 26 & 1 == 1 }
        public var usbCommunicationsCapable: Bool { raw >> 25 & 1 == 1 }
        public var noUSBSuspend: Bool { raw >> 24 & 1 == 1 }
        public var unchunkedExtendedMessages: Bool { raw >> 23 & 1 == 1 }
        public var eprCapable: Bool { raw >> 22 & 1 == 1 }
        public var operatingCurrent: Double { Double(raw >> 10 & 1023) * 10 / 1000 }
        public var maxCurrent: Double { Double(raw & 1023) * 10 / 1000 }
        public var batteryOperatingPower: Double { Double(raw >> 10 & 1023) * 250 / 1000 }
        public var batteryMaxPower: Double { Double(raw & 1023) * 250 / 1000 }
        public var ppsOutputVoltage: Double { Double(raw >> 9 & 4095) * 20 / 1000 }
        public var ppsOperatingCurrent: Double { Double(raw & 127) * 50 / 1000 }
        public var avsOutputVoltage: Double { Double(raw >> 9 & 4095) * 25 / 1000 }
        public var avsOperatingCurrent: Double { Double(raw & 127) * 50 / 1000 }
    }

    public struct Message: Sendable, Equatable {
        /// 1 for SOP' (first byte 0xC0), else 0.
        public var sopType: UInt8
        public var sopSequence: UInt8
        public var header: Header
        public var headerRaw: UInt16
        public var extendedHeaderRaw: UInt16?
        public var extendedHeader: ExtendedHeader?
        public var dataObjects: [UInt32]
        public var crc: UInt32
        /// Message name, or "Unknown Control" / "Unknown Data" / "Unknown Extended".
        public var name: String
        public var capabilities: [PowerDataObject]?
        public var request: RequestDataObject?
        /// The PDO copy carried by an EPR_Request.
        public var copyOfPDO: PowerDataObject?
        /// Raw bytes of an extended message's data (including its extended header).
        public var extendedData: [UInt8]?

        public var sopLabel: String { "SOP" + String(repeating: "*", count: Int(sopType)) }
        public var direction: String { header.portPowerRole == 1 ? "SRC->SNK" : "SNK->SRC" }
        public var revision: String { "V\(header.specRevision + 1)" }
        public var crcText: String { hex(crc, width: 8) }
        public var headerText: String { hex(headerRaw, width: 4) }
    }

    public static func decode(_ t: [UInt8]) -> Message? {
        guard t.count >= 7 else { return nil }
        func byte(_ i: Int) -> UInt32 { i >= 0 && i < t.count ? UInt32(t[i]) : 0 }
        func word(_ i: Int) -> UInt32 { byte(i + 3) << 24 | byte(i + 2) << 16 | byte(i + 1) << 8 | byte(i) }

        let sop: UInt8 = t[0] & 0xF0 == 0xC0 ? 1 : 0
        let headerRaw = UInt16(byte(2) << 8 | byte(1))
        let header = Header(headerRaw)
        let count = Int(header.dataObjectCount)
        let base = 3
        var dataLength = count * 4
        var objects: [UInt32] = []
        let extRaw: UInt16? = header.extended ? UInt16(byte(4) << 8 | byte(3)) : nil
        let ext = extRaw.map(ExtendedHeader.init)
        let type = header.messageType

        if let ext, type == 17 {
            if ext.chunked && !ext.requestChunk {
                if ext.chunkNumber == 0 {
                    for k in 0..<max(count - 1, 0) { objects.append(word(base + 2 + k * 4)) }
                } else {
                    for k in stride(from: 1, to: count, by: 1) { objects.append(word(base + k * 4)) }
                }
            } else {
                dataLength = 0
            }
        } else {
            for k in 0..<count { objects.append(word(base + k * 4)) }
        }

        var m = Message(sopType: sop, sopSequence: t[0] & 15, header: header, headerRaw: headerRaw,
                        extendedHeaderRaw: extRaw, extendedHeader: ext, dataObjects: objects,
                        crc: word(base + dataLength), name: "")
        if header.extended {
            m.name = extendedNames[type] ?? "Unknown Extended"
            m.extendedData = Array(t[min(base, t.count)..<min(base + dataLength, t.count)])
            if m.name == "EPR_Source_Capabilities" || m.name == "EPR_Sink_Capabilities" {
                m.capabilities = objects.map(PowerDataObject.init)
            }
        } else if count == 0 {
            m.name = controlNames[type] ?? "Unknown Control"
        } else {
            m.name = dataNames[type] ?? "Unknown Data"
            switch m.name {
            case "Source_Capabilities", "Sink_Capabilities":
                m.capabilities = objects.map(PowerDataObject.init)
            case "Request" where !objects.isEmpty:
                m.request = RequestDataObject(raw: objects[0])
            case "EPR_Request" where objects.count >= 2:
                m.request = RequestDataObject(raw: objects[0])
                m.copyOfPDO = PowerDataObject(objects[1])
            default:
                break
            }
        }
        return m
    }

    // MARK: Table notes

    /// Note column of the PD table. `lastSourceCapabilities` is the most
    /// recent Source_Capabilities seen, used to describe a Request.
    public static func note(for m: Message?, lastSourceCapabilities: [PowerDataObject]) -> String {
        guard let m else { return "" }
        switch m.name {
        case "Source_Capabilities", "EPR_Source_Capabilities", "Sink_Capabilities", "EPR_Sink_Capabilities":
            return capabilitiesNote(m.capabilities ?? [])
        case "Request":
            guard let rdo = m.request else { return "" }
            let pos = rdo.position
            if pos > 0 && lastSourceCapabilities.count >= pos {
                return requestNote(rdo, pdo: lastSourceCapabilities[pos - 1])
            }
            return requestNote(rdo, pdo: nil)
        case "EPR_Request":
            guard let rdo = m.request else { return "" }
            return requestNote(rdo, pdo: m.copyOfPDO)
        default:
            return ""
        }
    }

    static func range(_ lo: Double, _ hi: Double) -> String { "\(toFixed(lo, 2))~\(toFixed(hi, 2))V" }

    public static func capabilitiesNote(_ caps: [PowerDataObject]) -> String {
        var parts: [String] = []
        let fixed = caps.compactMap { if case .fixed(let f) = $0 { f.voltage } else { nil } }
        if !fixed.isEmpty { parts.append("Fixed: " + fixed.map { "\(toFixed($0, 2))V" }.joined(separator: "  ")) }
        let variable = caps.compactMap { if case .variable(let lo, let hi, _) = $0 { range(lo, hi) } else { nil } }
        if !variable.isEmpty { parts.append("Variable: " + variable.joined(separator: "  ")) }
        let battery = caps.compactMap { if case .battery(let lo, let hi, _) = $0 { range(lo, hi) } else { nil } }
        if !battery.isEmpty { parts.append("Battery: " + battery.joined(separator: "  ")) }
        var apdo: [String] = []
        let pps = caps.compactMap { if case .pps(let lo, let hi, _, _) = $0 { range(lo, hi) } else { nil } }
        if !pps.isEmpty { apdo.append("PPS: " + pps.joined(separator: "  ")) }
        let spr = caps.compactMap { pdo -> String? in
            guard case .sprAVS(let a15, let a20, _) = pdo else { return nil }
            return "9-15V \(toFixed(a15, 2))A 15-20V \(toFixed(a20, 2))A"
        }
        let epr = caps.compactMap { if case .eprAVS(let lo, let hi, _, _) = $0 { range(lo, hi) } else { nil } }
        if !spr.isEmpty { apdo.append("AVS: " + spr.joined(separator: "  ")) }
        else if !epr.isEmpty { apdo.append("AVS: " + epr.joined(separator: "  ")) }
        if !apdo.isEmpty { parts.append(apdo.joined(separator: "  ")) }
        return parts.joined(separator: "  ")
    }

    static func requestNote(_ rdo: RequestDataObject, pdo: PowerDataObject?) -> String {
        var label = "", volts = ""
        switch pdo {
        case .fixed(let f)?: (label, volts) = ("Fixed:", "\(toFixed(f.voltage.rounded(.toNearestOrAwayFromZero), 2))V")
        case .variable(let lo, let hi, _)?: (label, volts) = ("Variable:", range(lo, hi))
        case .battery(let lo, let hi, _)?: (label, volts) = ("Battery:", range(lo, hi))
        case .pps(let lo, let hi, _, _)?: (label, volts) = ("PPS:", range(lo, hi))
        case .sprAVS?: (label, volts) = ("SPR_AVS:", "9.00~15.00V/15.00~20.00V")
        case .eprAVS(let lo, let hi, _, _)?: (label, volts) = ("AVS:", range(lo, hi))
        case .reservedAPDO?, nil: break
        }
        let operating: String
        switch label {
        case "Battery:": operating = "\(toFixed(rdo.batteryOperatingPower, 2))W"
        case "PPS:": operating = "\(toFixed(rdo.ppsOutputVoltage, 2))V,\(toFixed(rdo.ppsOperatingCurrent, 2))A"
        case "AVS:", "SPR_AVS:": operating = "\(toFixed(rdo.avsOutputVoltage, 2))V,\(toFixed(rdo.avsOperatingCurrent, 2))A"
        default: operating = "\(toFixed(rdo.operatingCurrent, 2))A"
        }
        let text = "Pos:\(rdo.position) \(label)\(volts.isEmpty ? "" : volts + ",")\(operating)"
        return text.trimmingCharacters(in: .whitespaces)
    }
}

import Foundation
