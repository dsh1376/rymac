import SwiftUI
import RykenAnalyzer

/// Side panel next to the protocol table: what the captured messages show
/// about the charger's capabilities and the current power contract.
struct ProtocolSummaryPanel: View {
    let summary: ProtocolSummary

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                switch summary {
                case .pd(let s): PDSummaryContent(s: s)
                case .ufcs(let s): UFCSSummaryContent(s: s)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(.fill.quinary)
    }
}

private struct PDSummaryContent: View {
    let s: PD.Summary

    var body: some View {
        if s.sourceCapabilities.isEmpty && s.eprSourceCapabilities.isEmpty && s.sinkCapabilities.isEmpty {
            SummaryEmpty(text: String(localized: "收到 Source_Capabilities 后在这里显示充电器的档位"))
            if let c = s.contract { contract(c) }
        } else {
            if !s.sourceCapabilities.isEmpty || !s.eprSourceCapabilities.isEmpty {
                SummarySection(title: String(localized: "支持协议")) {
                    TagFlow(tags: tags)
                    if s.maxPower > 0 {
                        Text("最大 \(watts(s.maxPower))").font(.title3.weight(.semibold)).monospacedDigit()
                    }
                    if let f = s.sourceFlags, !flags(f).isEmpty {
                        Text(flags(f).joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if !s.sourceCapabilities.isEmpty {
                SummarySection(title: String(localized: "供电档位 (PDO)")) {
                    PDOList(pdos: s.sourceCapabilities, selected: s.contract.flatMap { $0.epr ? nil : $0.index })
                }
            }
            if !s.eprSourceCapabilities.isEmpty {
                SummarySection(title: String(localized: "EPR 档位")) {
                    PDOList(pdos: s.eprSourceCapabilities, selected: s.contract.flatMap { $0.epr ? $0.index : nil })
                }
            }
            if let c = s.contract { contract(c) }
            if !s.sinkCapabilities.isEmpty {
                SummarySection(title: String(localized: "设备需求 (Sink PDO)")) {
                    PDOList(pdos: s.sinkCapabilities, selected: nil)
                }
            }
            Text("QC、SCP、AFC 等走 D+/D− 的快充协议由测试仪屏幕检测，不经 USB 上报，这里只显示 PD 报文里的信息。")
                .font(.caption2).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var tags: [String] {
        var out: [String] = []
        switch s.sourceRevision {
        case 0?: out.append("PD 1.0")
        case 1?: out.append("PD 2.0")
        case 2?: out.append(s.eprCapable ? "PD 3.1" : "PD 3.0")
        default: break
        }
        if s.hasPPS { out.append("PPS") }
        if s.hasSPRAVS { out.append("SPR AVS") }
        if s.eprCapable { out.append("EPR") }
        if s.hasEPRAVS { out.append("EPR AVS") }
        return out
    }

    private func flags(_ f: PD.PowerDataObject.Fixed) -> [String] {
        var out: [String] = []
        if f.dualRolePower { out.append(String(localized: "双角色供电")) }
        if f.dualRoleData { out.append(String(localized: "双角色数据")) }
        if f.usbCommunicationsCapable { out.append(String(localized: "USB 通信")) }
        if f.unconstrainedPower { out.append(String(localized: "外部供电")) }
        if f.usbSuspendSupported { out.append(String(localized: "USB 挂起")) }
        return out
    }

    @ViewBuilder private func contract(_ c: PD.Summary.Contract) -> some View {
        SummarySection(title: String(localized: "当前请求")) {
            HStack(spacing: 8) {
                Text(verbatim: c.epr ? "EPR PDO \(c.index + 1)" : "PDO \(c.index + 1)").font(.callout.weight(.semibold))
                StateBadge(state: c.state)
                if let power = c.requestedPower {
                    Spacer(minLength: 0)
                    Text(watts(power)).font(.headline).monospacedDigit()
                }
            }
            if let pdo = c.pdo, !PD.Summary.isEmptySlot(pdo) {
                Text(requestText(c.request, pdo)).font(.callout).monospacedDigit()
            }
            if c.request.capabilityMismatch {
                Text("设备报告能力不匹配：现有档位满足不了它的需求").font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private func requestText(_ r: PD.RequestDataObject, _ pdo: PD.PowerDataObject) -> String {
        switch pdo {
        case .fixed(let f):
            String(localized: "\(volts(f.voltage)) · 工作 \(amps(r.operatingCurrent)) · 最大 \(amps(r.maxCurrent))")
        case .variable:
            String(localized: "工作 \(amps(r.operatingCurrent)) · 最大 \(amps(r.maxCurrent))")
        case .battery:
            String(localized: "最大 \(watts(r.batteryMaxPower))")
        case .pps:
            "\(volts(r.ppsOutputVoltage)) · \(amps(r.ppsOperatingCurrent))"
        case .sprAVS, .eprAVS:
            "\(volts(r.avsOutputVoltage)) · \(amps(r.avsOperatingCurrent))"
        case .reservedAPDO:
            ""
        }
    }
}

private struct UFCSSummaryContent: View {
    let s: UFCS.Summary

    var body: some View {
        if s.outputModes.isEmpty {
            SummaryEmpty(text: String(localized: "收到输出能力报文后在这里显示充电器的模式"))
        } else {
            SummarySection(title: String(localized: "支持协议")) {
                TagFlow(tags: ["UFCS"])
                Text("最大 \(watts(s.maxPower))").font(.title3.weight(.semibold)).monospacedDigit()
            }
            SummarySection(title: String(localized: "输出模式")) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(s.outputModes, id: \.raw) { m in
                        SummaryRow(index: Int(m.modeNumber), selected: s.request?.modeNumber == m.modeNumber,
                                   kind: String(localized: "模式"),
                                   value: "\(volts(m.minVolts))–\(volts(m.maxVolts))",
                                   detail: "\(amps(m.minAmps))–\(amps(m.maxAmps)) · \(watts(m.maxVolts * m.maxAmps))")
                    }
                }
            }
        }
        if let r = s.request {
            SummarySection(title: String(localized: "当前请求")) {
                HStack(spacing: 8) {
                    Text("模式 \(Int(r.modeNumber))").font(.callout.weight(.semibold))
                    Spacer(minLength: 0)
                    Text(watts(r.requestedPower)).font(.headline).monospacedDigit()
                }
                Text(verbatim: "\(volts(r.voltage)) · \(amps(r.current))").font(.callout).monospacedDigit()
            }
        }
    }
}

// MARK: Building blocks

private struct PDOList: View {
    let pdos: [PD.PowerDataObject]
    let selected: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // Keep the original positions: empty EPR slots are hidden but still counted.
            ForEach(Array(pdos.enumerated()).filter { !PD.Summary.isEmptySlot($0.element) }, id: \.offset) { i, p in
                SummaryRow(index: i + 1, selected: i == selected, kind: p.supplyType, value: value(p), detail: detail(p))
            }
        }
    }

    private func value(_ p: PD.PowerDataObject) -> String {
        switch p {
        case .fixed(let f): volts(f.voltage)
        case .variable(let lo, let hi, _), .battery(let lo, let hi, _), .pps(let lo, let hi, _, _), .eprAVS(let lo, let hi, _, _):
            "\(volts(lo))–\(volts(hi))"
        case .sprAVS: "9–20 V"
        case .reservedAPDO: "—"
        }
    }

    private func detail(_ p: PD.PowerDataObject) -> String {
        let power = PD.Summary.power(p).map(watts)
        switch p {
        case .fixed(let f): return [amps(f.maxCurrent), power].compactMap { $0 }.joined(separator: " · ")
        case .variable(_, _, let i): return [amps(i), power].compactMap { $0 }.joined(separator: " · ")
        case .pps(_, _, let i, let limited):
            return [amps(i), power, limited ? String(localized: "功率受限") : nil].compactMap { $0 }.joined(separator: " · ")
        case .battery, .eprAVS: return power ?? ""
        case .sprAVS(let a15, let a20, _): return "15 V \(amps(a15)) · 20 V \(amps(a20))"
        case .reservedAPDO: return String(localized: "APDO（保留）")
        }
    }
}

private struct SummaryRow: View {
    let index: Int
    let selected: Bool
    let kind: String
    let value: String
    let detail: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: "\(index)").foregroundStyle(.secondary).frame(width: 16, alignment: .trailing)
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(value).fontWeight(.semibold)
                    Text(kind).font(.caption).foregroundStyle(.secondary)
                }
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint) }
        }
        .font(.callout).monospacedDigit()
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(selected ? AnyShapeStyle(.tint.opacity(0.12)) : AnyShapeStyle(.clear),
                    in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
    }
}

private struct SummarySection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
            content
        }
    }
}

private struct SummaryEmpty: View {
    let text: String

    var body: some View {
        Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

private struct StateBadge: View {
    let state: PD.Summary.ContractState

    var body: some View {
        let (text, color): (String, Color) = switch state {
        case .requested: (String(localized: "已请求"), .secondary)
        case .accepted: (String(localized: "已接受"), .blue)
        case .ready: (String(localized: "已生效"), .green)
        case .rejected: (String(localized: "被拒绝"), .red)
        case .waiting: (String(localized: "等待中"), .orange)
        }
        Text(text).font(.caption.weight(.semibold)).foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(color.opacity(0.14), in: Capsule())
    }
}

/// Tags that wrap onto new lines.
private struct TagFlow: View {
    let tags: [String]

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(tags, id: \.self) { tag in
                Text(tag).font(.caption.weight(.semibold))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: Theme.Radius.chip))
                    .foregroundStyle(.tint)
            }
        }
    }
}

private struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        return CGSize(width: rows.map(\.width).max() ?? 0, height: rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for i in row.items {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [(items: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(items: [Int], width: CGFloat, height: CGFloat)] = []
        for (i, view) in subviews.enumerated() {
            let size = view.sizeThatFits(.unspecified)
            if let last = rows.last, last.width + spacing + size.width <= width {
                rows[rows.count - 1].items.append(i)
                rows[rows.count - 1].width += spacing + size.width
                rows[rows.count - 1].height = max(last.height, size.height)
            } else {
                rows.append(([i], size.width, size.height))
            }
        }
        return rows
    }
}

// MARK: Number formatting

private func number(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0...2)).grouping(.never)) }
private func volts(_ v: Double) -> String { "\(number(v)) V" }
private func amps(_ v: Double) -> String { "\(number(v)) A" }
private func watts(_ v: Double) -> String { "\(number(v)) W" }
