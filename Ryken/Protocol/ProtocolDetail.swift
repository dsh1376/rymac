import Foundation
import RykenAnalyzer

/// Field list for the inspector under the protocol table.
enum ProtocolDetail {
    static func fields(_ row: ProtocolRow) -> [(String, String)] {
        var out: [(String, String)] = [(String(localized: "时间"), row.time), ("VBUS / IBUS", row.bus),
                                       (String(localized: "原始数据"), row.rawHex)]
        if let m = row.pd { out += pd(m) } else if let m = row.ufcs { out += ufcs(m) } else {
            out.append((String(localized: "解析"), String(localized: "无法解析")))
        }
        if !row.note.isEmpty { out.append((row.pd != nil ? String(localized: "备注") : String(localized: "摘要"), row.note)) }
        return out
    }

    static func pd(_ m: PD.Message) -> [(String, String)] {
        let h = m.header
        let role = h.portDataRole == 1 ? "DFP" : "UFP"
        var out: [(String, String)] = [
            (String(localized: "消息"), m.name), ("SOP", m.sopLabel), (String(localized: "方向"), m.direction),
            ("Header", String(localized: "\(m.headerText)  类型 \(h.messageType) · 数据角色 \(role) · 修订 \(m.revision) · ID \(h.messageID) · 对象 \(h.dataObjectCount)")),
            ("CRC", m.crcText),
        ]
        if let e = m.extendedHeader {
            out.append((String(localized: "扩展 Header"), "chunked \(e.chunked) · chunk \(e.chunkNumber) · request \(e.requestChunk) · size \(e.dataSize)"))
        }
        for (k, raw) in m.dataObjects.enumerated() {
            out.append((String(localized: "对象 \(k + 1)"), String(format: "0x%08X", raw)))
        }
        if let caps = m.capabilities {
            for (k, p) in caps.enumerated() { out.append(("PDO \(k + 1)", describe(p))) }
        }
        if let r = m.request {
            out.append(("RDO", String(format: "0x%08X  ", r.raw) + String(localized: "位置 \(r.position) · GiveBack \(yes(r.giveBack)) · 能力不匹配 \(yes(r.capabilityMismatch)) · USB 通信 \(yes(r.usbCommunicationsCapable)) · 无 USB 挂起 \(yes(r.noUSBSuspend)) · Unchunked \(yes(r.unchunkedExtendedMessages)) · EPR \(yes(r.eprCapable))")))
            out.append(("RDO (Fixed/Variable)", String(localized: "工作 \(f2(r.operatingCurrent)) A · 最大 \(f2(r.maxCurrent)) A")))
            out.append(("RDO (Battery)", String(localized: "工作 \(f2(r.batteryOperatingPower)) W · 最大 \(f2(r.batteryMaxPower)) W")))
            out.append(("RDO (PPS)", String(format: "%.2f V · %.2f A", r.ppsOutputVoltage, r.ppsOperatingCurrent)))
            out.append(("RDO (AVS)", String(format: "%.2f V · %.2f A", r.avsOutputVoltage, r.avsOperatingCurrent)))
        }
        if let p = m.copyOfPDO { out.append((String(localized: "PDO 副本"), describe(p))) }
        if let ext = m.extendedData, !ext.isEmpty {
            out.append((String(localized: "扩展数据"), ext.map { String(format: "%02X", $0) }.joined(separator: " ")))
        }
        return out
    }

    static func describe(_ p: PD.PowerDataObject) -> String {
        switch p {
        case .fixed(let f):
            var flags: [String] = []
            if f.dualRolePower { flags.append(String(localized: "双角色供电")) }
            if f.usbSuspendSupported { flags.append(String(localized: "USB 挂起")) }
            if f.unconstrainedPower { flags.append(String(localized: "外部供电")) }
            if f.usbCommunicationsCapable { flags.append(String(localized: "USB 通信")) }
            if f.dualRoleData { flags.append(String(localized: "双角色数据")) }
            if f.unchunkedExtendedMessages { flags.append("Unchunked") }
            if f.eprCapable { flags.append("EPR") }
            return String(format: "Fixed %.2f V · %.2f A", f.voltage, f.maxCurrent) + (flags.isEmpty ? "" : " · " + flags.joined(separator: " · "))
        case .variable(let lo, let hi, let i): return String(format: "Variable %.2f–%.2f V · %.2f A", lo, hi, i)
        case .battery(let lo, let hi, let w): return String(format: "Battery %.2f–%.2f V · %.2f W", lo, hi, w)
        case .pps(let lo, let hi, let i, let limited):
            return String(format: "PPS %.2f–%.2f V · %.2f A", lo, hi, i) + (limited ? " · " + String(localized: "功率受限") : "")
        case .sprAVS(let a15, let a20, _): return String(format: "SPR AVS 9–15 V %.2f A · 15–20 V %.2f A", a15, a20)
        case .eprAVS(let lo, let hi, let pdp, _): return String(format: "EPR AVS %.2f–%.2f V · PDP %d W", lo, hi, pdp)
        case .reservedAPDO: return String(localized: "APDO（保留）")
        }
    }

    static func ufcs(_ m: UFCS.Message) -> [(String, String)] {
        let h = m.header
        let address = UFCS.localized(UFCS.deviceDescription(h.deviceAddress))
        var out: [(String, String)] = [
            (String(localized: "消息"), UFCS.localized(m.commandName.isEmpty ? m.kind : m.commandName)),
            ("Header", String(localized: "\(h.text)  地址 \(address) · 编号 \(h.messageNumber) · 版本 \(h.protocolVersion) · 类型 \(m.kind)")),
            ("CRC", m.crcText),
        ]
        if let d = m.data { out.append((String(localized: "数据"), d.map { String(format: "%02X", $0) }.joined(separator: " "))) }
        switch m.detail {
        case .outputCapabilities(let modes)?:
            for mode in modes {
                let step = mode.voltageStep == 1 ? 20.0 : 10.0
                out.append((String(localized: "模式 \(mode.modeNumber)"),
                            String(format: "%.2f–%.2f V · %.2f–%.2f A", Double(mode.minVoltage) * step / 1000,
                                   Double(mode.maxVoltage) * step / 1000, Double(mode.minCurrent) / 100,
                                   Double(mode.maxCurrent) / 100)))
            }
        case .request(let mode, let v, let i, _)?:
            out.append((String(localized: "请求"), String(localized: "模式 \(mode)") + String(format: " · %.2f V · %.2f A", Double(v) / 100, Double(i) / 100)))
        case .sourceInformation(let ti, let tu, let v, let i, _)?:
            out.append((String(localized: "供电设备"), String(localized: "内部 \(temp(ti)) · USB \(temp(tu))") + String(format: " · %.2f V · %.2f A", Double(v) / 100, Double(i) / 100)))
        case .sinkInformation(let tb, let tu, let v, let i, _)?:
            out.append((String(localized: "充电设备"), String(localized: "电池 \(temp(tb)) · USB \(temp(tu))") + String(format: " · %.2f V · %.2f A", Double(v) / 100, Double(i) / 100)))
        case .cableInformation(let cv, let tv, let r, let v, let i, _)?:
            out.append((String(localized: "线缆"), String(localized: "厂商 \(hex4(cv)) · 标签 \(hex4(tv)) · \(r) mΩ · 最大 \(v) V · \(i) A")))
        case .deviceInformation(let dv, let cv, let hw, let sw)?:
            out.append((String(localized: "设备"), String(localized: "厂商 \(hex4(dv)) · 芯片 \(hex4(cv)) · 硬件 \(hex4(hw)) · 软件 \(hex4(sw))")))
        case .errorInformation(let bits, let errors)?:
            out.append((String(localized: "错误"), String(format: "0x%08X ", bits) + errors.map(UFCS.localized).joined(separator: " | ")))
        case .watchdog(let ms)?:
            out.append((String(localized: "看门狗"), ms == 0 ? String(localized: "关闭") : "\(ms) ms"))
        case .refuse(let n, let t, let c, _, _)?:
            let reason = UFCS.localized(m.detail!.refuseReasonText ?? "")
            out.append((String(localized: "拒绝"), String(localized: "编号 \(n) · 类型 \(t) · 命令 \(c) · \(reason)")))
        case .testRequest(let precise, let addr, let type, let number, _)?:
            let target = UFCS.localized(UFCS.deviceDescription(addr))
            out.append((String(localized: "测试请求"), String(localized: "精度 \(yes(precise)) · 地址 \(target) · 类型 \(type) · 编号 \(number)")))
        case .vendor(let id, _)?:
            out.append((String(localized: "厂商 ID"), String(format: "0x%04X", id)))
        case .invalid(let message)?:
            out.append((String(localized: "错误"), UFCS.localized(message)))
        case .verifyRequest, .verifyResponse, .bytes, nil:
            break
        }
        return out
    }

    private static func yes(_ b: Bool) -> String { b ? String(localized: "是") : String(localized: "否") }
    private static func temp(_ t: Int?) -> String { t.map { "\($0) °C" } ?? "--" }
    private static func f2(_ v: some BinaryFloatingPoint) -> String { String(format: "%.2f", Double(v)) }
    private static func hex4<T: BinaryInteger>(_ v: T) -> String { String(format: "0x%04X", Int(v)) }
}
