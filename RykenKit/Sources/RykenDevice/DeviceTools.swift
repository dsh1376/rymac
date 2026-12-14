import Foundation
import RykenProtocol

/// Counters cover one HID connection. The firmware shares its modulo-10
/// counter between measurements, protocol messages and file transfers.
public struct LinkDiagnostics: Equatable, Sendable {
    public private(set) var measurements = 0
    public private(set) var protocolReports = 0
    public private(set) var crcErrors = 0
    public private(set) var malformed = 0
    public private(set) var sequenceBreaks = 0
    public private(set) var missingLowerBound = 0
    private var last: UInt8?

    static func validCRC(_ b: [UInt8]) -> Bool {
        guard b.count >= 5, b[0] == deviceHeader || b[0] == hostHeader else { return false }
        let n = Int(b[1])
        guard n >= 5, n <= b.count else { return false }
        return crc16(b.prefix(n - 2)) == UInt16(b[n - 2]) << 8 | UInt16(b[n - 1])
    }

    mutating func observe(_ b: [UInt8], trackSequence: Bool) {
        guard b.count >= 3 else { malformed += 1; return }
        switch b[2] {
        case FrameCommand.measurement: measurements += 1
        case FrameCommand.protocolMessage: protocolReports += 1
        case 9, 10: break
        default: return
        }
        guard b[1] >= 5, b[1] <= b.count else { malformed += 1; return }
        if !Self.validCRC(b) { crcErrors += 1 }
        guard trackSequence, b.count == reportLength, b[63] <= 9 else { last = nil; return }
        let seq = b[63]
        if let last, seq != (last + 1) % 10 {
            sequenceBreaks += 1
            if seq != last { missingLowerBound += (Int(seq) - Int(last) + 9) % 10 }
        }
        last = seq
    }
}

public enum DeviceToolError: LocalizedError, Equatable {
    case unavailable, busy, timeout, invalidResponse, ambiguous, changed, invalidProfile, writeUnverified, tooManyRecords

    public var errorDescription: String? {
        switch self {
        case .unavailable: String(localized: "此操作需要已连接的 RK-X3 V2.01。", bundle: .module)
        case .busy: String(localized: "设备忙，请等当前操作完成。", bundle: .module)
        case .timeout: String(localized: "设备未及时回复。", bundle: .module)
        case .invalidResponse: String(localized: "数据不完整或校验失败，请改用 RKX3 资源盘。", bundle: .module)
        case .ambiguous: String(localized: "文件名前缀重复，请从 RKX3 资源盘读取。", bundle: .module)
        case .changed: String(localized: "设备内容已变化，请重新读取。", bundle: .module)
        case .invalidProfile: String(localized: "档案格式无效，请检查名称和四个数据字。", bundle: .module)
        case .writeUnverified: String(localized: "无法确认写入结果，请重新读取档案，避免重复追加。", bundle: .module)
        case .tooManyRecords: String(localized: "机身离线记录超过 5 个，USB 目录无法完整返回。请在机身删除多余记录，或改用 RKX3 资源盘。", bundle: .module)
        }
    }
}

/// One entry of the tester's `0:/data` directory as command 0x09 reports it.
///
/// V2.01 has no long file names: the tester creates `data/%02d-%dms.bin` and
/// `data/%02d-%dSec.bin`, and FatFs stores them as upper-case 8.3 names. The
/// reply carries the first eight bytes of that name and the file size / 4 as
/// a 16-bit count, so files over 262,140 bytes report their count modulo 65,536.
public struct OfflineRecord: Identifiable, Sendable, Equatable {
    public enum Issue: Sendable, Equatable {
        /// Not a name the tester writes. Download is refused.
        case unknownName
        /// Another entry has the same first six bytes; command 0x0A would read the first of them.
        case ambiguous
        /// The tester sends nothing for an empty file.
        case empty
    }

    public var id: Int { index }
    public let index: Int
    /// `07-10MS.bin`, or the raw prefix for an entry with an unknown name.
    public let name: String
    /// Points (4 bytes each), modulo 65,536.
    public let points: Int
    public let issue: Issue?
    let prefix: [UInt8]

    public var canDownload: Bool { issue == nil }
    /// Record interval from the name, as `RykenFiles.binIntervalMs` reads it.
    public var stem: String { String(name.prefix { $0 != "." }) }

    /// The firmware builds this reply on its stack with room for five entries;
    /// more overflow the 64-byte report.
    public static let maximumEntries = 5

    static func directory(_ b: [UInt8]) throws -> [Self] {
        guard b.count >= 4, b[2] == 9 else { throw DeviceToolError.invalidResponse }
        guard b[3] <= UInt8(maximumEntries), Int(b[1]) <= reportLength else { throw DeviceToolError.tooManyRecords }
        guard LinkDiagnostics.validCRC(b), Int(b[1]) == 6 + 10 * Int(b[3]) else { throw DeviceToolError.invalidResponse }
        let raw = (0..<Int(b[3])).map { i in
            let offset = 4 + i * 10
            return (prefix: Array(b[offset..<offset + 8]), points: Int(b[offset + 8]) << 8 | Int(b[offset + 9]))
        }
        return raw.enumerated().map { i, entry in
            let text = String(decoding: entry.prefix.prefix { $0 != 0 }, as: UTF8.self)
            let stem = String(text.prefix { $0 != "." })
            let known = stem.uppercased().wholeMatch(of: /[0-9]{2}-[1-9][0-9]*(MS|SEC)/) != nil
            let shared = raw.indices.contains { $0 != i && raw[$0].prefix.prefix(6) == entry.prefix.prefix(6) }
            let issue: Issue? = !known ? .unknownName : shared ? .ambiguous : entry.points == 0 ? .empty : nil
            return Self(index: i, name: known ? stem + ".bin" : text, points: entry.points, issue: issue, prefix: entry.prefix)
        }
    }

    /// True when `count` bytes can be this record: the reported count is the
    /// size / 4 modulo 65,536. A cut-off last record leaves 1–3 extra bytes,
    /// which the `.bin` reader ignores.
    func matchesSize(_ count: Int) -> Bool {
        count >= points * 4 && (count / 4) % 65_536 == points
    }
}

/// The four words are ID Header, Cert Stat, Product and Cable VDO.
public struct MarkerProfile: Sendable, Equatable, Identifiable {
    public var id: Int { slot }
    public let slot: Int
    public let words: [UInt32]
    private let label: [UInt8]
    public var name: String { String(decoding: label.prefix { $0 != 0 }, as: UTF8.self) }

    public init(slot: Int, name: String, words: [UInt32]) throws {
        guard (1...5).contains(slot), (1...19).contains(name.utf8.count), words.count == 4,
              name.utf8.allSatisfy({ (32...126).contains($0) }), !name.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw DeviceToolError.invalidProfile
        }
        self.slot = slot
        self.label = Array(name.utf8) + Array(repeating: 0, count: 20 - name.utf8.count)
        self.words = words
    }

    init(report b: [UInt8]) throws {
        guard b.count == reportLength, b.starts(with: [0xa5, 0xa5, 1]), (1...5).contains(b[3]) else {
            throw DeviceToolError.invalidResponse
        }
        slot = Int(b[3])
        label = Array(b[4..<24])
        words = stride(from: 24, to: 40, by: 4).map { i in
            b[i..<i+4].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        }
    }

    func packet(_ kind: UInt8) -> [UInt8] {
        var bytes = [0xa5, 0xa5, kind, UInt8(slot)] + label
        for word in words { bytes += withUnsafeBytes(of: word.bigEndian) { Array($0) } }
        return report(from: bytes)
    }

    private struct Archive: Codable {
        let format: String
        let reports: [[UInt8]]
    }

    public static func backup(_ profiles: [Self]) throws -> Data {
        try JSONEncoder().encode(Archive(format: "RyMac-eMarker-1", reports: profiles.map { $0.packet(1) }))
    }

    public static func restore(_ data: Data) throws -> [Self] {
        guard data.count <= 8192, let archive = try? JSONDecoder().decode(Archive.self, from: data),
              archive.format == "RyMac-eMarker-1", archive.reports.count <= 5 else { throw DeviceToolError.invalidProfile }
        return try archive.reports.enumerated().map { i, b in
            let entry = try Self(report: b)
            guard entry.slot == i + 1 else { throw DeviceToolError.invalidProfile }
            return entry
        }
    }
}
