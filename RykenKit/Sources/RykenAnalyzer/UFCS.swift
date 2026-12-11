/// UFCS (Universal Fast Charging Specification) message decoder, ported
/// from the original frontend (`work/js/app.pretty.js` 112165–112587:
/// `N3`, `oye`, `_ye` and the data decoders, summary `yye`).
///
/// Input is the tester's raw 0x30 payload: an optional `0xAA` prefix, a
/// big-endian 16-bit header, the command and data, then a 1-byte CRC.
public enum UFCS {
    public static let controlNames: [UInt8: String] = [
        0: "Ping", 1: "ACK", 2: "NCK", 3: "Accept", 4: "Soft_Reset", 5: "Power_Ready",
        6: "Get_Output_Capabilities", 7: "Get_Source_Info", 8: "Get_Sink_Info", 9: "Get_Cable_Info",
        10: "Get_Device_Info", 11: "Get_Error_Info", 12: "Detect_Cable_Info", 13: "Start_Cable_Detect",
        14: "End_Cable_Detect", 15: "Exit_UFCS_Mode",
    ]
    public static let dataNames: [UInt8: String] = [
        1: "Output_Capabilities", 2: "Request", 3: "Source_Information", 4: "Sink_Information",
        5: "Cable_Information", 6: "Device_Information", 7: "Error_Information", 8: "Config_Watchdog",
        9: "Refuse", 10: "Verify_Request", 11: "Verify_Response", 255: "Test_Request",
    ]
    static let refuseReasons: [UInt8: String] = [
        1: "无法识别的命令或数据", 2: "不支持的命令或数据", 3: "设备忙，暂无响应",
        4: "充电设备请求的输出电压、电流或功率超出范围", 5: "其它原因",
    ]
    static let errorBits: [String] = [
        "输出OVP", "输出UVP", "输出OCP", "输出SCP", "USB接口OTP", "设备内部/电池OTP", "COOP", "D-OVP",
        "D+OVP", "输入OVP", "输入WP", "漏电流超标", "输入掉电", "CRC异常导致关闭输出", "看门狗溢出",
    ]

    public enum MessageType: UInt8, Sendable {
        case control = 0, data = 1, vendor = 2

        public var description: String {
            switch self {
            case .control: "控制消息"
            case .data: "数据消息"
            case .vendor: "厂家自定义消息"
            }
        }
    }

    public static func deviceDescription(_ address: UInt8) -> String {
        switch address & 7 {
        case 1: "供电设备"
        case 2: "充电设备"
        case 3: "线缆电子标签"
        default: "保留"
        }
    }

    public struct Header: Sendable, Equatable {
        public var raw: UInt16
        public var deviceAddress: UInt8 { UInt8(raw >> 13 & 7) }
        public var messageNumber: UInt8 { UInt8(raw >> 9 & 15) }
        public var protocolVersion: UInt8 { UInt8(raw >> 3 & 63) }
        public var messageType: UInt8 { UInt8(raw & 7) }
        public var text: String { hex(raw, width: 4) }
    }

    public struct OutputMode: Sendable, Equatable {
        public var raw: UInt64
        public var modeNumber: UInt8 { UInt8(raw >> 60 & 0xF) }
        public var currentStep: UInt8 { UInt8(raw >> 57 & 0x7) }
        public var voltageStep: UInt8 { UInt8(raw >> 56 & 0x1) }
        public var maxVoltage: UInt16 { UInt16(raw >> 40 & 0xFFFF) }
        public var minVoltage: UInt16 { UInt16(raw >> 24 & 0xFFFF) }
        public var maxCurrent: UInt16 { UInt16(raw >> 8 & 0xFFFF) }
        public var minCurrent: UInt16 { UInt16(raw & 0xFF) }
    }

    public enum Detail: Sendable, Equatable {
        case outputCapabilities([OutputMode])
        case request(modeNumber: UInt8, voltage: UInt16, current: UInt16, raw: UInt64)
        /// Temperatures in °C, nil when the raw byte is 0.
        case sourceInformation(internalTemperature: Int?, usbTemperature: Int?, voltage: UInt16, current: UInt16, raw: UInt64)
        case sinkInformation(batteryTemperature: Int?, usbTemperature: Int?, batteryVoltage: UInt16, chargeCurrent: UInt16, raw: UInt64)
        case cableInformation(cableVendorID: UInt16, tagVendorID: UInt16, resistanceMilliohm: UInt16, maxVoltage: UInt8, maxCurrent: UInt8, raw: UInt64)
        case deviceInformation(deviceVendorID: UInt16, chipVendorID: UInt16, hardwareVersion: UInt16, softwareVersion: UInt16)
        case errorInformation(bits: UInt32, errors: [String])
        case watchdog(timeoutMs: UInt16)
        case refuse(number: UInt8, type: UInt8, command: UInt8, reason: UInt8, raw: UInt32)
        case verifyRequest(keyID: UInt8?, random: [UInt8])
        case verifyResponse(encrypted: [UInt8], random: [UInt8])
        case testRequest(enablePrecision: Bool, deviceAddress: UInt8, messageType: UInt8, messageNumber: UInt8, raw: UInt16)
        case vendor(id: UInt16, bytes: [UInt8])
        case bytes([UInt8])
        /// Data with the wrong length for its command; the text is the original's message.
        case invalid(String)

        public var refuseReasonText: String? {
            guard case .refuse(_, _, _, let reason, _) = self else { return nil }
            return refuseReasons[reason] ?? "未知原因"
        }
    }

    public struct Message: Sendable, Equatable {
        public var header: Header
        public var crc: UInt8
        /// "CONTROL", "DATA", "VENDOR" or "Unknown".
        public var kind: String
        /// Command name, "Custom_Msg" for vendor messages, "未知命令" if unknown.
        public var commandName: String
        public var commandCode: UInt8?
        public var dataLength: Int
        public var data: [UInt8]?
        public var detail: Detail?
        public var rawText: String
        public var crcText: String { hex(crc, width: 2) }
    }

    public static func decode(_ input: [UInt8]) -> Message? {
        let e = input
        guard e.count >= 4 else { return nil }
        let r = e[0] == 0xAA ? 1 : 0
        let header = Header(raw: UInt16(e[r]) << 8 | UInt16(e[r + 1]))
        var m = Message(header: header, crc: e[e.count - 1], kind: "", commandName: "", commandCode: nil,
                        dataLength: 0, data: nil, detail: nil, rawText: hexBytes(e))
        switch MessageType(rawValue: header.messageType) {
        case .control:
            guard e.count == r + 4 else { return nil }
            let code = e[r + 2]
            m.kind = "CONTROL"
            m.commandName = controlNames[code] ?? "未知命令"
            m.commandCode = code
        case .data:
            guard e.count >= 5 else { return nil }
            let code = e[r + 2]
            let length = Int(e[r + 3])
            if e.count > 5 {
                guard e.count == r + 4 + length + 1 else { return nil }
                let payload = Array(e[(r + 4)..<(r + 4 + length)])
                m.data = payload
                m.detail = detail(command: code, payload)
            }
            m.kind = "DATA"
            m.commandName = dataNames[code] ?? "未知命令"
            m.commandCode = code
            m.dataLength = length
        case .vendor:
            guard e.count >= r + 6 else { return nil }
            let id = UInt16(e[r + 2]) << 8 | UInt16(e[r + 3])
            let length = Int(e[r + 4])
            guard e.count == r + 5 + length + 1 else { return nil }
            let payload = Array(e[(r + 5)..<(r + 5 + length)])
            m.data = payload
            m.detail = .vendor(id: id, bytes: payload)
            m.kind = "VENDOR"
            m.commandName = "Custom_Msg"
            m.dataLength = length
        case nil:
            m.kind = "Unknown"
        }
        return m
    }

    static func be(_ b: [UInt8]) -> UInt64 { b.reduce(0) { $0 << 8 | UInt64($1) } }
    static func temperature(_ raw: UInt64) -> Int? { raw == 0 ? nil : Int(raw) - 50 }

    static func detail(command: UInt8, _ d: [UInt8]) -> Detail {
        switch command {
        case 1:
            return .outputCapabilities(stride(from: 0, to: d.count / 8 * 8, by: 8).map { OutputMode(raw: be(Array(d[$0..<$0 + 8]))) })
        case 2:
            guard d.count == 8 else { return .invalid("Request数据长度应为8字节") }
            let r = be(d)
            return .request(modeNumber: UInt8(r >> 60 & 0xF), voltage: UInt16(r >> 16 & 0xFFFF), current: UInt16(r & 0xFFFF), raw: r)
        case 3:
            guard d.count == 8 else { return .invalid("Source信息长度应为8字节") }
            let r = be(d)
            return .sourceInformation(internalTemperature: temperature(r >> 40 & 0xFF), usbTemperature: temperature(r >> 32 & 0xFF),
                                      voltage: UInt16(r >> 16 & 0xFFFF), current: UInt16(r & 0xFFFF), raw: r)
        case 4:
            guard d.count == 8 else { return .invalid("Sink信息长度应为8字节") }
            let r = be(d)
            return .sinkInformation(batteryTemperature: temperature(r >> 40 & 0xFF), usbTemperature: temperature(r >> 32 & 0xFF),
                                    batteryVoltage: UInt16(r >> 16 & 0xFFFF), chargeCurrent: UInt16(r & 0xFFFF), raw: r)
        case 5:
            guard d.count == 8 else { return .invalid("Cable信息长度应为8字节") }
            let r = be(d)
            return .cableInformation(cableVendorID: UInt16(r >> 48 & 0xFFFF), tagVendorID: UInt16(r >> 32 & 0xFFFF),
                                     resistanceMilliohm: UInt16(r >> 16 & 0xFFFF), maxVoltage: UInt8(r >> 8 & 0xFF),
                                     maxCurrent: UInt8(r & 0xFF), raw: r)
        case 6:
            guard d.count == 8 else { return .invalid("Device信息长度应为8字节") }
            let r = be(d)
            return .deviceInformation(deviceVendorID: UInt16(r >> 48 & 0xFFFF), chipVendorID: UInt16(r >> 32 & 0xFFFF),
                                      hardwareVersion: UInt16(r >> 16 & 0xFFFF), softwareVersion: UInt16(r & 0xFFFF))
        case 7:
            guard d.count == 4 else { return .invalid("Error信息长度应为4字节") }
            let r = UInt32(be(d))
            return .errorInformation(bits: r, errors: (0...14).filter { r & (1 << $0) != 0 }.map { errorBits[$0] })
        case 8:
            guard d.count == 2 else { return .invalid("Watchdog配置长度应为2字节") }
            return .watchdog(timeoutMs: UInt16(be(d)))
        case 9:
            guard d.count == 4 else { return .invalid("Refuse信息长度应为4字节") }
            let r = UInt32(be(d))
            return .refuse(number: UInt8(r >> 24 & 15), type: UInt8(r >> 16 & 7), command: UInt8(r >> 8 & 255),
                           reason: UInt8(r & 255), raw: r)
        case 10:
            return .verifyRequest(keyID: d.first, random: Array(d.dropFirst()))
        case 11:
            return .verifyResponse(encrypted: Array(d.prefix(32)), random: Array(d.dropFirst(32)))
        case 255:
            guard d.count == 2 else { return .bytes(d) }
            let r = UInt16(be(d))
            return .testRequest(enablePrecision: r >> 15 & 1 == 1, deviceAddress: UInt8(r >> 11 & 7),
                                messageType: UInt8(r >> 8 & 7), messageNumber: UInt8(r & 255), raw: r)
        default:
            return .bytes(d)
        }
    }

    /// Summary column of the UFCS table.
    public static func summary(for m: Message?) -> String {
        guard let m else { return "" }
        switch (m.commandName, m.detail) {
        case ("Output_Capabilities", .outputCapabilities(let modes)?):
            return modes.map { mode in
                let step = mode.voltageStep == 1 ? 20.0 : 10.0
                let lo = Double(mode.minVoltage) * step / 1000, hi = Double(mode.maxVoltage) * step / 1000
                let ilo = Double(mode.minCurrent) / 100, ihi = Double(mode.maxCurrent) / 100
                return "\(span(lo, hi, "V")), \(span(ilo, ihi, "A"))"
            }.joined(separator: "  ")
        case ("Request", .request(_, let v, let i, _)?):
            return "\(toFixed(Double(v) / 100, 2))V, \(toFixed(Double(i) / 100, 2))A"
        case ("Error_Information", .errorInformation(_, let errors)?):
            return errors.joined(separator: " | ")
        default:
            return ""
        }
    }

    static func span(_ lo: Double, _ hi: Double, _ unit: String) -> String {
        lo == hi ? "\(toFixed(lo, 2))\(unit)" : "\(toFixed(lo, 2))-\(toFixed(hi, 2))\(unit)"
    }
}
