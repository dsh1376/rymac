import Foundation
import RykenData
import RykenProtocol

/// File formats of the original Windows host (0.5.5), as ported in
/// `ryken-mac/src-tauri/src/importer.rs`:
///
/// - `.rdb` / `.rpd` / `.rud`: a JSON object with every byte XORed with 0x55.
///   Plain JSON (first non-blank byte `{` or `[`) from early Tauri builds
///   also opens.
/// - `.bin`: 4 byte records, big endian `i16` voltage (mV) and `u16`
///   current (mA); the interval comes from a `<n>MS` / `<n>SEC` suffix of the
///   file name, default 1000 ms (also used for a suffix longer than one day).
public enum RykenFile {
    public static let xorKey: UInt8 = 0x55
    public static let version = 1
    public static let defaultBinIntervalMs = 1000
    /// Longest interval read from a file: one day.
    static let maximumIntervalMs = 86_400_000

    public enum ReadError: Error, Equatable, CustomStringConvertible {
        case notUTF8
        case invalidJSON(String)
        case wrongType(String)

        public var description: String {
            switch self {
            case .notUTF8: String(localized: "解码失败（非 UTF-8 文本）", bundle: .module)
            case .invalidJSON(let e): String(localized: "JSON 解析失败: \(e)", bundle: .module)
            case .wrongType(let t): String(localized: "文件类型不符: \(t)", bundle: .module)
            }
        }
    }

    // MARK: Envelope

    /// Decodes file bytes to a JSON value.
    public static func decode(_ data: Data) throws(ReadError) -> Any {
        var bytes = [UInt8](data)
        let firstText = bytes.first { !($0 == 0x20 || $0 == 0x09 || $0 == 0x0A || $0 == 0x0D) }
        if firstText != UInt8(ascii: "{") && firstText != UInt8(ascii: "[") {
            for i in bytes.indices { bytes[i] ^= xorKey }
        }
        guard String(bytes: bytes, encoding: .utf8) != nil else { throw .notUTF8 }
        do {
            return try JSONSerialization.jsonObject(with: Data(bytes), options: [.fragmentsAllowed])
        } catch {
            throw .invalidJSON(error.localizedDescription)
        }
    }

    /// XORs JSON text into file bytes.
    public static func encode(json: String) -> Data {
        Data(json.utf8.map { $0 ^ xorKey })
    }

    // MARK: .rdb

    /// Reads a `.rdb` file. `fallbackTitle` is used when the file has no
    /// `chartTitle` (bare record arrays).
    public static func readRecording(_ data: Data, fallbackTitle: String, calendar: Calendar = .current) throws(ReadError) -> Recording {
        let root = try decode(data)
        let items: [Any]
        var title = fallbackTitle
        var stats: [String: Any]?
        var interval = 200
        if let array = root as? [Any] {
            items = array
        } else if let object = root as? [String: Any] {
            if let type = object["type"] as? String, type != "regular_data" { throw .wrongType(type) }
            items = object["data"] as? [Any] ?? []
            title = object["chartTitle"] as? String ?? fallbackTitle
            stats = object["stats"] as? [String: Any]
            // Point times without a time text are index × interval; a day at most keeps that in Int64.
            if let poll = (object["pollInterval"] as? NSNumber)?.intValue, (1...maximumIntervalMs).contains(poll) {
                interval = poll
            }
        } else {
            throw .invalidJSON("root is neither object nor array")
        }
        var rec = Recording(title: title, intervalMs: interval)
        rec.reserveCapacity(items.count)
        var startDate: Date?
        var previousWallTime: Date?
        for case let item as [String: Any] in items {
            var p = Point(timeMs: Int64(rec.count) * Int64(interval))
            switch (item["time"] as? String).flatMap({ TimeText.parse($0, calendar: calendar, after: previousWallTime) }) {
            case .elapsed(let ms)?: p.timeMs = ms
            case .wallClock(let date)?:
                let start = startDate ?? date
                // A span that does not fit in Int64 milliseconds keeps the index time.
                guard let ms = Int64(exactly: (date.timeIntervalSince(start) * 1000).rounded()) else { break }
                startDate = start
                previousWallTime = date
                p.timeMs = ms
            case nil: break
            }
            p.voltage = float(item, "voltage")
            p.current = float(item, "current")
            p.power = (item["power"] as? NSNumber)?.floatValue ?? p.voltage * p.current
            p.dPlus = float(item, "d_plus", "dPlus")
            p.dMinus = float(item, "d_minus", "dMinus")
            p.cc1 = float(item, "cc1")
            p.cc2 = float(item, "cc2")
            p.temperature = (item["temperature"] as? NSNumber).map {
                UInt16(Double.minimum(Double.maximum($0.doubleValue.rounded(), 0), Double(UInt16.max)))
            }
            p.phoneBattery = float(item, "phone_power", "phonePower")
            p.charge = float(item, "charge")
            p.energy = float(item, "energy")
            rec.append(p)
        }
        if let startDate {
            rec.startDate = startDate
            rec.timeStyle = .wallClock
        }
        rec.framesRead = (stats?["total_read"] as? NSNumber)?.int64Value ?? Int64(rec.count)
        rec.elapsedMs = (stats?["elapsed_time"] as? NSNumber)?.int64Value ?? 0
        return rec
    }

    /// Writes a `.rdb` file. Record keys keep the original `RegularData`
    /// field order; top-level keys are sorted, as serde_json's map writes them.
    public static func write(_ rec: Recording, createdAt: Date = Date(), calendar: Calendar = .current) -> Data {
        var json = "{\"chartTitle\":\(quote(rec.title)),\"count\":\(rec.count),"
        json += "\"created_at\":\(quote(rfc3339(createdAt))),\"data\":["
        json.reserveCapacity(rec.count * 230)
        for i in 0..<rec.count {
            let p = rec[i]
            if i > 0 { json += "," }
            json += "{\"voltage\":\(num(p.voltage)),\"current\":\(num(p.current)),\"power\":\(num(p.power)),"
            json += "\"d_plus\":\(num(p.dPlus)),\"d_minus\":\(num(p.dMinus)),\"cc1\":\(num(p.cc1)),\"cc2\":\(num(p.cc2)),"
            json += "\"temperature\":\(p.temperature.map(String.init) ?? "null"),\"phone_power\":\(num(p.phoneBattery)),"
            json += "\"charge\":\(num(p.charge)),\"energy\":\(num(p.energy)),\"time\":\(quote(rec.timeText(at: i, calendar: calendar)))}"
        }
        let elapsed = max(rec.elapsedMs, rec.time.last ?? 0)
        json += "],\"pollInterval\":\(rec.intervalMs),"
        json += "\"stats\":{\"elapsed_time\":\(elapsed),\"total_read\":\(max(rec.framesRead, Int64(rec.count)))},"
        json += "\"type\":\"regular_data\",\"version\":\(version)}"
        return encode(json: json)
    }

    // MARK: .rpd / .rud

    public static func fileType(for kind: ProtocolKind) -> String { kind == .pd ? "protocol_pd" : "protocol_ufcs" }
    public static func protocolName(for kind: ProtocolKind) -> String { kind == .pd ? "PD" : "UFCS" }

    public static func readProtocolLog(_ data: Data, kind: ProtocolKind) throws(ReadError) -> ProtocolLog {
        let root = try decode(data)
        let messages: [Any], bus: [Any]
        if let array = root as? [Any] {
            messages = array
            bus = []
        } else if let object = root as? [String: Any] {
            if let type = object["type"] as? String, type != fileType(for: kind) { throw .wrongType(type) }
            messages = object["protocolData"] as? [Any] ?? []
            bus = object["protocolRegularData"] as? [Any] ?? []
        } else {
            throw .invalidJSON("root is neither object nor array")
        }
        var log = ProtocolLog(kind: kind)
        for case let m as [String: Any] in messages {
            let bytes = (m["protocol_data"] as? [NSNumber] ?? []).map { UInt8(clamping: $0.intValue) }
            guard !bytes.isEmpty else { continue }
            log.messages.append(ProtocolMessage(bytes: bytes, time: m["time"] as? String ?? "",
                                                voltage: float(m, "voltage"), current: float(m, "current")))
        }
        for case let b as [String: Any] in bus {
            log.bus.append(BusSample(voltage: float(b, "voltage"), current: float(b, "current"),
                                     cc1: float(b, "cc1"), cc2: float(b, "cc2"),
                                     dPlus: float(b, "d_plus", "dPlus"), dMinus: float(b, "d_minus", "dMinus"),
                                     time: b["time"] as? String ?? ""))
        }
        return log
    }

    public static func write(_ log: ProtocolLog, framesRead: Int64, elapsedMs: Int64, createdAt: Date = Date()) -> Data {
        var json = "{\"created_at\":\(quote(rfc3339(createdAt))),\"protocolData\":["
        json += log.messages.map { m in
            "{\"protocol_data\":[\(m.bytes.map(String.init).joined(separator: ","))],\"time\":\(quote(m.time)),"
                + "\"voltage\":\(num(m.voltage)),\"current\":\(num(m.current))}"
        }.joined(separator: ",")
        json += "],\"protocolRegularData\":["
        json += log.bus.map { b in
            "{\"voltage\":\(num(b.voltage)),\"current\":\(num(b.current)),\"cc1\":\(num(b.cc1)),\"cc2\":\(num(b.cc2)),"
                + "\"d_plus\":\(num(b.dPlus)),\"d_minus\":\(num(b.dMinus)),\"time\":\(quote(b.time))}"
        }.joined(separator: ",")
        json += "],\"protocolType\":\"\(protocolName(for: log.kind))\","
        json += "\"stats\":{\"elapsed_time\":\(elapsedMs),\"total_read\":\(framesRead)},"
        json += "\"type\":\"\(fileType(for: log.kind))\",\"version\":\(version)}"
        return encode(json: json)
    }

    // MARK: .bin

    /// Interval from a `.bin` file stem: digits right before an `MS` or `SEC`
    /// suffix, case-insensitive.
    public static func binIntervalMs(stem: String) -> Int {
        let upper = stem.uppercased()
        let (prefix, scale): (Substring, Int)
        if upper.hasSuffix("MS") { (prefix, scale) = (upper.dropLast(2), 1) }
        else if upper.hasSuffix("SEC") { (prefix, scale) = (upper.dropLast(3), 1000) }
        else { return defaultBinIntervalMs }
        let digits = prefix.reversed().prefix { $0.isASCII && $0.isNumber }
        guard let n = Int(String(digits.reversed())), n <= maximumIntervalMs / scale else { return defaultBinIntervalMs }
        return n * scale
    }

    /// Decodes `.bin` records. Charge (Ah) and energy (Wh) include the current
    /// record, as the original loop at 0x14060229f does.
    public static func readBin(_ data: Data, title: String, intervalMs: Int) -> Recording {
        var rec = Recording(title: title, intervalMs: intervalMs)
        let hours = Double(intervalMs) / 3_600_000
        var charge = 0.0, energy = 0.0
        let bytes = [UInt8](data)
        rec.reserveCapacity(bytes.count / 4)
        var k = 0
        while k + 4 <= bytes.count {
            var p = Point(timeMs: Int64(k / 4) * Int64(intervalMs))
            p.voltage = Float(Int16(bitPattern: UInt16(bytes[k]) << 8 | UInt16(bytes[k + 1]))) / 1000
            p.current = Float(UInt16(bytes[k + 2]) << 8 | UInt16(bytes[k + 3])) / 1000
            p.power = p.voltage * p.current
            charge += Double(p.current) * hours
            energy += Double(p.power) * hours
            p.charge = Float(charge)
            p.energy = Float(energy)
            rec.append(p)
            k += 4
        }
        rec.framesRead = Int64(rec.count)
        rec.elapsedMs = rec.time.last ?? 0
        return rec
    }

    // MARK: CSV

    /// CSV with a `# title` line and one row per point.
    public static func csv(_ rec: Recording) -> String {
        let ed = rec.values(.energyShare)
        var out = "# \(rec.title)\ntime,voltage,current,power,cc1,cc2,dPlus,dMinus,temperature,phonePower,charge,energy,ed\n"
        for i in 0..<rec.count {
            let p = rec[i]
            out += rec.timeText(at: i) + ","
            out += String(format: "%.5f,%.5f,%.5f,%.2f,%.2f,%.2f,%.2f,", p.voltage, p.current, p.power,
                          p.cc1, p.cc2, p.dPlus, p.dMinus)
            out += (p.temperature.map(String.init) ?? "") + ","
            out += String(format: "%.1f,%.5f,%.5f,%.1f\n", p.phoneBattery, p.charge, p.energy, ed[i])
        }
        return out
    }

    // MARK: Helpers

    private static func float(_ object: [String: Any], _ keys: String...) -> Float {
        for k in keys { if let n = object[k] as? NSNumber { return n.floatValue } }
        return 0
    }

    /// Shortest round-trip text of a Float, as serde_json writes f32.
    static func num(_ v: Float) -> String {
        guard v.isFinite else { return "0.0" }
        return "\(v)"
    }

    static func quote(_ s: String) -> String {
        var out = "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case _ where u.value < 0x20: out += String(format: "\\u%04x", u.value)
            default: out.unicodeScalars.append(u)
            }
        }
        return out + "\""
    }

    static func rfc3339(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        f.timeZone = .current
        return f.string(from: date)
    }
}
