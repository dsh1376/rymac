import Foundation
import Testing
@testable import RykenAnalyzer

/// Compares the Swift decoders with the original frontend's JavaScript on a
/// seeded corpus. Regenerate the fixture with `tools/analyzer-golden/extract.sh`.
nonisolated(unsafe) let golden: [String: Any] = {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/analyzer-golden.json")
    let data = try! Data(contentsOf: url)
    return try! JSONSerialization.jsonObject(with: data) as! [String: Any]
}()

func cases(_ key: String) -> [(bytes: [UInt8], out: [String: Any]?)] {
    (golden[key] as! [[String: Any]]).map { c in
        ((c["bytes"] as! [NSNumber]).map { UInt8($0.intValue) }, c["out"] as? [String: Any])
    }
}

func same(_ a: Any?, _ b: Any?) -> Bool {
    switch (a, b) {
    case (nil, nil): true
    case (nil, is NSNull), (is NSNull, nil): true
    case let (x?, y?): (x as AnyObject).isEqual(y as AnyObject)
    default: false
    }
}

// MARK: PD

func project(_ p: PD.PowerDataObject) -> [String: Any] {
    switch p {
    case .fixed(let f):
        ["supplyType": "Fixed", "voltageV": f.voltage, "maxCurrentA": f.maxCurrent, "peakCurrent": Int(f.peakCurrent),
         "eprCapable": f.eprCapable, "dualRolePower": f.dualRolePower]
    case .variable(let lo, let hi, let i):
        ["supplyType": "Variable", "minVoltageV": lo, "maxVoltageV": hi, "maxCurrentA": i]
    case .battery(let lo, let hi, let w):
        ["supplyType": "Battery", "minVoltageV": lo, "maxVoltageV": hi, "maxPowerW": w]
    case .pps(let lo, let hi, let i, let limited):
        ["supplyType": "PPS", "apdoType": "SPR_PPS", "minVoltageV": lo, "maxVoltageV": hi, "maxCurrentA": i, "ppsPowerLimited": limited]
    case .sprAVS(let a15, let a20, let peak):
        ["supplyType": "AVS", "apdoType": "SPR_AVS", "maxCurrent15A": a15, "maxCurrent20A": a20, "peakCurrent": Int(peak)]
    case .eprAVS(let lo, let hi, let pdp, let peak):
        ["supplyType": "AVS", "apdoType": "EPR_AVS", "minVoltageV": lo, "maxVoltageV": hi, "pdpW": Int(pdp), "peakCurrent": Int(peak)]
    case .reservedAPDO:
        ["supplyType": "APDO", "apdoType": "Reserved"]
    }
}

func project(_ m: PD.Message, note: String) -> [String: Any] {
    let h = m.header
    var out: [String: Any] = [
        "name": m.name,
        "header": ["messageType": Int(h.messageType), "portDataRole": Int(h.portDataRole), "specRevision": Int(h.specRevision),
                   "portPowerRole": Int(h.portPowerRole), "messageId": Int(h.messageID),
                   "numberOfDataObjects": Int(h.dataObjectCount), "extended": h.extended ? 1 : 0,
                   "sopType": Int(m.sopType), "sopSequence": Int(m.sopSequence)],
        "headerHex": m.headerText,
        "dataObjects": m.dataObjects.map(Int.init),
        "crc": Int(m.crc),
        "note": note,
    ]
    out["extendedHeader"] = m.extendedHeader.map { e in
        ["chunked": e.chunked, "chunkNumber": Int(e.chunkNumber), "requestChunk": e.requestChunk,
         "reserved": Int(e.reserved), "dataSize": Int(e.dataSize)] as [String: Any]
    }
    out["extendedDataBytesHex"] = m.extendedData.map(hexBytes)
    out["capabilities"] = m.capabilities.map { $0.map(project) }
    out["rdo"] = m.request.map { Int($0.raw) }
    out["copyOfPDO"] = m.copyOfPDO.map(project)
    return out
}

@Suite struct PDDifferentialTests {
    @Test func matchesOriginalDecoderAndNotes() {
        var lastCaps: [PD.PowerDataObject] = []
        var compared = 0
        for (i, c) in cases("pd").enumerated() {
            let m = PD.decode(c.bytes)
            if let m, m.name == "Source_Capabilities" { lastCaps = m.capabilities ?? [] }
            let note = PD.note(for: m, lastSourceCapabilities: lastCaps)
            guard let expected = c.out else {
                #expect(m == nil, "case \(i): JS returned null for \(c.bytes)")
                continue
            }
            guard let m else { Issue.record("case \(i): Swift returned nil for \(c.bytes)"); continue }
            let actual = project(m, note: note)
            for key in Set(expected.keys).union(actual.keys) where !same(actual[key], expected[key]) {
                Issue.record("case \(i) \(key): swift \(String(describing: actual[key])) js \(String(describing: expected[key]))")
            }
            compared += 1
        }
        #expect(compared > 500)
    }
}

// MARK: UFCS

func jsHex(_ v: some BinaryInteger, _ width: Int) -> String {
    let s = String(v, radix: 16)
    return String(repeating: "0", count: max(0, width - s.count)) + s
}

func project(_ d: UFCS.Detail?) -> [String: Any] {
    guard let d else { return [:] }
    switch d {
    case .outputCapabilities(let modes):
        return ["modeCount": modes.count, "description": "供电设备支持\(modes.count)种输出模式",
                "modes": modes.map { m in
                    ["modeNumber": Int(m.modeNumber), "currentStep": Int(m.currentStep), "voltageStep": Int(m.voltageStep),
                     "maxVoltage": Int(m.maxVoltage), "minVoltage": Int(m.minVoltage), "maxCurrent": Int(m.maxCurrent),
                     "minCurrent": Int(m.minCurrent), "rawHex": jsHex(m.raw, 16)] as [String: Any]
                }]
    case .request(let mode, let v, let i, let raw):
        return ["modeNumber": Int(mode), "requestVoltage": Int(v), "requestCurrent": Int(i), "rawHex": jsHex(raw, 16)]
    case .sourceInformation(let ti, let tu, let v, let i, let raw):
        return ["internalTemperature_C": ti ?? NSNull(), "usbTemperature_C": tu ?? NSNull(),
                "outputVoltage": Int(v), "outputCurrent": Int(i), "rawHex": jsHex(raw, 16)]
    case .sinkInformation(let tb, let tu, let v, let i, let raw):
        return ["batteryTemperature_C": tb ?? NSNull(), "usbTemperature_C": tu ?? NSNull(),
                "batteryVoltage": Int(v), "chargeCurrent": Int(i), "rawHex": jsHex(raw, 16)]
    case .cableInformation(let cv, let tv, let r, let v, let i, let raw):
        return ["cableVendorId": Int(cv), "tagVendorId": Int(tv), "cableResistance_mOhm": Int(r),
                "maxVoltage": Int(v), "maxCurrent": Int(i), "rawHex": jsHex(raw, 16)]
    case .deviceInformation(let dv, let cv, let hw, let sw):
        let raw = [dv >> 8, dv & 255, cv >> 8, cv & 255, hw >> 8, hw & 255, sw >> 8, sw & 255].map { Int($0) }
        return ["deviceVendorId": Int(dv), "protocolChipVendorId": Int(cv), "hardwareVersion": Int(hw),
                "softwareVersion": Int(sw), "rawBytes": raw]
    case .errorInformation(let bits, let errors):
        let bin = String(bits, radix: 2)
        return ["errorBitsBin": String(repeating: "0", count: 32 - bin.count) + bin, "errors": errors,
                "watchdogOverflow": bits & (1 << 14) != 0, "crcError": bits & (1 << 13) != 0, "rawHex": jsHex(bits, 8)]
    case .watchdog(let ms):
        return ["timeoutMs": Int(ms), "enabled": ms != 0, "description": ms == 0 ? "关闭看门狗" : "看门狗超时时间: \(ms)ms"]
    case .refuse(let n, let t, let c, let reason, let raw):
        let typeText = UFCS.MessageType(rawValue: t)?.description ?? "未知"
        return ["refusedMessage": ["number": Int(n), "type": Int(t), "command": Int(c), "typeDescription": typeText],
                "reason": ["code": Int(reason), "description": d.refuseReasonText!], "rawHex": jsHex(raw, 8)]
    case .verifyRequest(let key, let random):
        var o: [String: Any] = ["randomData": random.map(Int.init), "randomDataHex": random.map { jsHex($0, 2) }.joined()]
        if let key { o["keyId"] = Int(key) }
        return o
    case .verifyResponse(let enc, let random):
        return ["encryptedData": enc.map(Int.init), "randomData": random.map(Int.init)]
    case .testRequest(let precise, let addr, let type, let number, let raw):
        return ["enablePrecision": precise, "reserved": raw >> 14 & 1 == 1, "deviceAddress": Int(addr),
                "deviceDescription": UFCS.deviceDescription(addr), "messageType": Int(type),
                "messageTypeDesc": UFCS.MessageType(rawValue: type)?.description ?? "保留/未知",
                "messageNumber": Int(number), "rawHex": "0x" + jsHex(raw, 4).uppercased(),
                "rawBytes": [Int(raw >> 8), Int(raw & 255)]]
    case .vendor(let id, let bytes):
        return ["vendorId": Int(id), "rawBytes": bytes.map(Int.init)]
    case .bytes(let b):
        return ["rawBytes": b.map(Int.init)]
    case .invalid(let message):
        return ["error": message]
    }
}

@Suite struct UFCSDifferentialTests {
    @Test func matchesOriginalDecoderAndSummary() {
        var compared = 0
        for (i, c) in cases("ufcs").enumerated() {
            let m = UFCS.decode(c.bytes)
            guard let expected = c.out else {
                #expect(m == nil, "case \(i): JS returned null for \(c.bytes)")
                continue
            }
            guard let m else { Issue.record("case \(i): Swift returned nil for \(c.bytes)"); continue }
            let actual: [String: Any] = [
                "header": Int(m.header.raw), "kind": m.kind, "commandName": m.commandName,
                "command": m.commandCode.map { Int($0) as Any } ?? NSNull(),
                "vendor": { if case .vendor(let id, _)? = m.detail { Int(id) } else { NSNull() } }(),
                "dataLength": m.dataLength, "dataHex": m.data.map(hexBytes) ?? NSNull(),
                "crc": m.crcText, "rawHex": m.rawText, "detailed": project(m.detail), "summary": UFCS.summary(for: m),
            ]
            for key in Set(expected.keys).union(actual.keys) where !same(actual[key], expected[key]) {
                Issue.record("case \(i) \(key): swift \(String(describing: actual[key])) js \(String(describing: expected[key]))")
            }
            compared += 1
        }
        #expect(compared > 500)
    }
}
