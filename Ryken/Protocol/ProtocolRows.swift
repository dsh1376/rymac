import Foundation
import RykenAnalyzer
import RykenData
import RykenProtocol

/// One decoded message as the protocol table shows it.
struct ProtocolRow: Identifiable {
    let id: Int
    let time: String
    let voltage: Float
    let current: Float
    let raw: [UInt8]
    let pd: PD.Message?
    let ufcs: UFCS.Message?
    /// PD note or UFCS summary.
    let note: String

    var rawHex: String { raw.map { String(format: "%02X", $0) }.joined(separator: " ") }
    var bus: String { String(format: "%.3f V / %.3f A", voltage, current) }

    // PD columns, as in the original PD table.
    var sop: String { pd?.sopLabel ?? "" }
    var direction: String { pd?.direction ?? "" }
    var messageID: String { pd.map { "\($0.header.messageID)" } ?? "" }
    var objectCount: String { pd.map { "\($0.header.dataObjectCount)" } ?? "" }
    var revision: String { pd?.revision ?? "" }

    // UFCS columns, as in the original UFCS table.
    var address: String { ufcs.map { UFCS.localized(UFCS.deviceDescription($0.header.deviceAddress)) } ?? "" }
    var messageNumber: String { ufcs.map { "\($0.header.messageNumber)" } ?? "" }
    var pin: String {
        switch (ufcs?.header.deviceAddress ?? 0) & 7 {
        case 1: "D-"
        case 2: "D+"
        case 3: "CABLE"
        default: ""
        }
    }

    var name: String {
        if let pd { return pd.name }
        if let ufcs { return UFCS.localized(ufcs.commandName.isEmpty ? ufcs.kind : ufcs.commandName) }
        return String(localized: "无法解析")
    }
}

/// Builds rows in order; PD Request notes need the last Source_Capabilities.
struct ProtocolRowBuilder {
    let kind: ProtocolKind
    private(set) var rows: [ProtocolRow] = []
    /// Capabilities and contract, from every message (not only the filtered rows).
    private(set) var summary: ProtocolSummary
    private var lastSourceCapabilities: [PD.PowerDataObject] = []
    private(set) var nextID: Int

    init(kind: ProtocolKind, firstID: Int = 0) {
        self.kind = kind
        nextID = firstID
        summary = kind == .pd ? .pd(PD.Summary()) : .ufcs(UFCS.Summary())
    }

    init(log: ProtocolLog) {
        self.init(kind: log.kind)
        append(log.messages)
    }

    mutating func append(_ messages: some Sequence<ProtocolMessage>) {
        for m in messages {
            var pd: PD.Message?, ufcs: UFCS.Message?, note = ""
            switch kind {
            case .pd:
                pd = PD.decode(m.bytes)
                if let pd, pd.name == "Source_Capabilities" { lastSourceCapabilities = pd.capabilities ?? [] }
                note = PD.note(for: pd, lastSourceCapabilities: lastSourceCapabilities)
                if let pd, case .pd(var s) = summary { s.apply(pd); summary = .pd(s) }
            case .ufcs:
                ufcs = UFCS.decode(m.bytes)
                note = UFCS.localizedSummary(for: ufcs)
                if let ufcs, case .ufcs(var s) = summary { s.apply(ufcs); summary = .ufcs(s) }
            }
            rows.append(ProtocolRow(id: nextID, time: m.time, voltage: m.voltage, current: m.current, raw: m.bytes,
                                    pd: pd, ufcs: ufcs, note: note))
            nextID += 1
        }
    }
}

enum ProtocolSummary: Equatable {
    case pd(PD.Summary)
    case ufcs(UFCS.Summary)
}
