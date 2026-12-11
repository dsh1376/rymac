import SwiftUI
import RykenData
import RykenProtocol

/// Protocol table of a saved capture.
struct ProtocolLogView: View {
    let log: ProtocolLog
    let live: Bool
    @State private var builder: ProtocolRowBuilder?

    var body: some View {
        Group {
            if let builder {
                ProtocolTable(kind: log.kind, rows: builder.rows, summary: builder.summary, follow: live)
            } else {
                ProgressView()
            }
        }
        .task { builder = ProtocolRowBuilder(log: log) }
    }
}

/// Message table with an inspector for the selected row and a text filter.
struct ProtocolTable: View {
    let kind: ProtocolKind
    let rows: [ProtocolRow]
    let summary: ProtocolSummary
    /// Scroll to new rows as they arrive.
    var follow: Bool
    @State private var selection: ProtocolRow.ID?
    @State private var filter = ""
    @State private var hideGoodCRC = false
    @AppStorage("protocolSummaryVisible") private var showSummary = true

    private var shown: [ProtocolRow] {
        rows.filter { row in
            (!hideGoodCRC || row.name != "GoodCRC") &&
            (filter.isEmpty || row.name.localizedCaseInsensitiveContains(filter) || row.note.localizedCaseInsensitiveContains(filter)
             || row.rawHex.localizedCaseInsensitiveContains(filter))
        }
    }

    var body: some View {
        let shown = self.shown
        let selectedRow = shown.first { $0.id == selection }
        let shownCount = shown.count == rows.count ? String(localized: "\(rows.count) 条") : String(localized: "\(shown.count) / \(rows.count) 条")
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                HStack(spacing: 5) {
                    Image(systemName: "line.3.horizontal.decrease").foregroundStyle(.secondary)
                    TextField("筛选消息、备注或数据", text: $filter).textFieldStyle(.plain)
                }
                .padding(.horizontal, 8).frame(width: 260, height: Theme.controlHeight)
                .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
                if kind == .pd { Toggle("隐藏 GoodCRC", isOn: $hideGoodCRC).toggleStyle(.checkbox) }
                Spacer()
                Text(shownCount).foregroundStyle(.secondary).monospacedDigit()
                Toggle(isOn: $showSummary) { Label("能力面板", systemImage: "sidebar.right").labelStyle(.iconOnly) }
                    .toggleStyle(.button).buttonStyle(.borderless)
                    .help(showSummary ? String(localized: "隐藏能力面板") : String(localized: "显示能力面板"))
            }
            .font(.callout)
            .padding(.horizontal, 16).padding(.vertical, 8)
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    ScrollViewReader { proxy in
                        table(shown)
                            .overlay {
                                if rows.isEmpty {
                                    Text(follow ? String(localized: "正在等待报文…") : String(localized: "这次抓包没有报文"))
                                        .font(.callout).foregroundStyle(.secondary)
                                }
                            }
                            .onChange(of: rows.last?.id) { _, _ in
                                if selectedRow == nil, let selection, let first = rows.first, selection < first.id {
                                    self.selection = nil
                                }
                                // .bottom centers the row horizontally and scrolls the cells away from the header.
                                if follow, selectedRow == nil, let last = shown.last { proxy.scrollTo(last.id, anchor: .bottomLeading) }
                            }
                    }
                    .frame(minHeight: 200, maxHeight: .infinity)
                    // Only when a message is selected, so an idle table keeps the height.
                    if let selectedRow {
                        Divider()
                        inspector(selectedRow).frame(height: 200)
                    }
                }
                if showSummary {
                    Divider()
                    ProtocolSummaryPanel(summary: summary).frame(width: 272)
                }
            }
        }
    }

    @ViewBuilder private func table(_ shown: [ProtocolRow]) -> some View {
        switch kind {
        case .pd:
            Table(shown, selection: $selection) {
                TableColumn("#") { Text("\($0.id + 1)").monospacedDigit() }.width(min: 36, ideal: 48)
                TableColumn("时间", value: \.time).width(min: 90, ideal: 100)
                TableColumn("SOP", value: \.sop).width(min: 40, ideal: 50)
                TableColumn("方向", value: \.direction).width(min: 70, ideal: 76)
                TableColumn("消息", value: \.name).width(min: 120, ideal: 170)
                TableColumn("ID", value: \.messageID).width(min: 24, ideal: 28)
                TableColumn("对象", value: \.objectCount).width(min: 30, ideal: 36)
                TableColumn("版本", value: \.revision).width(min: 30, ideal: 36)
                TableColumn("VBUS / IBUS", value: \.bus).width(min: 120, ideal: 140)
                TableColumn("备注", value: \.note)
            }
        case .ufcs:
            Table(shown, selection: $selection) {
                TableColumn("#") { Text("\($0.id + 1)").monospacedDigit() }.width(min: 36, ideal: 48)
                TableColumn("时间", value: \.time).width(min: 90, ideal: 100)
                TableColumn("地址", value: \.address).width(min: 70, ideal: 110)
                TableColumn("引脚", value: \.pin).width(min: 40, ideal: 50)
                TableColumn("消息", value: \.name).width(min: 120, ideal: 170)
                TableColumn("编号", value: \.messageNumber).width(min: 30, ideal: 36)
                TableColumn("VBUS / IBUS", value: \.bus).width(min: 120, ideal: 140)
                TableColumn("摘要", value: \.note)
            }
        }
    }

    private func inspector(_ row: ProtocolRow) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("#\(row.id + 1)").foregroundStyle(.secondary).monospacedDigit()
                    Text(row.name).font(.headline)
                    Text(row.time).foregroundStyle(.secondary).monospacedDigit()
                }
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 5) {
                    ForEach(Array(ProtocolDetail.fields(row).enumerated()), id: \.offset) { _, field in
                        GridRow {
                            Text(field.0).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                            Text(field.1).monospacedDigit().textSelection(.enabled)
                        }
                    }
                }
                .font(.callout)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(.fill.quinary)
    }
}
