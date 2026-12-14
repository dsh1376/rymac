import AppKit
import SwiftUI
import UniformTypeIdentifiers
import RykenDevice
import RykenFiles

/// Device information, link health, offline records and eMarker profiles
/// for one tester.
struct DeviceToolsView: View {
    let model: DeviceModel

    var body: some View {
        TabView {
            DeviceInfoTab(model: model).tabItem { Text("信息") }
            OfflineRecordsTab(model: model).tabItem { Text("离线记录") }
            MarkerProfilesTab(model: model).tabItem { Text("eMarker 档案") }
        }
        .padding(16)
        .frame(minWidth: 560, minHeight: 440)
        .navigationTitle(Text("设备工具 · \(model.title)"))
    }
}

// MARK: Information

private struct DeviceInfoTab: View {
    let model: DeviceModel
    @State private var diagnostics: LinkDiagnostics?

    var body: some View {
        Form {
            Section("设备") {
                LabeledContent("型号", value: model.info.product)
                if let id = model.identity ?? model.lastIdentity {
                    LabeledContent("产品序列号") { Text(id.serial).textSelection(.enabled) }
                    LabeledContent("硬件版本", value: id.hardwareVersion)
                    LabeledContent("固件版本", value: id.firmwareVersion)
                    LabeledContent("MCU 唯一 ID") { Text(id.mcuID).monospaced().textSelection(.enabled) }
                }
                LabeledContent("USB 序列号") { Text(model.info.usbSerial).monospaced().textSelection(.enabled) }
                if let location = model.info.usbLocationID {
                    LabeledContent("USB 位置") { Text(String(format: "0x%08X", location)).monospaced() }
                }
            }
            Section {
                if let d = diagnostics {
                    LabeledContent("测量帧") { Text(d.measurements.formatted()).monospacedDigit() }
                    LabeledContent("协议报文") { Text(d.protocolReports.formatted()).monospacedDigit() }
                    LabeledContent("校验错误") { count(d.crcErrors) }
                    LabeledContent("格式错误") { count(d.malformed) }
                    LabeledContent("序号中断") { count(d.sequenceBreaks) }
                    LabeledContent("至少丢失") { count(d.missingLowerBound) }
                } else {
                    Text("连接后显示本次连接的统计。").foregroundStyle(.secondary)
                }
            } header: {
                Text("USB 链路")
            } footer: {
                Text("固件 V2.01 在每个报告末尾写入 0–9 循环序号。序号中断说明有报告丢失，丢失数按序号差计算，是下限。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Text("亮度、休眠、唤醒、旋转、语言、按键、刷新率、校准等设置没有 USB 命令，只能在机身菜单中调整。配色和开机图片可在“机身外观”中通过 RKX3 资源盘修改。")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text("机身设置")
            }
        }
        .formStyle(.grouped)
        .task {
            while !Task.isCancelled {
                diagnostics = await model.linkDiagnostics()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func count(_ n: Int) -> some View {
        Text(n.formatted()).monospacedDigit().foregroundStyle(n == 0 ? Color.primary : .orange)
    }
}

// MARK: Offline records

private struct OfflineRecordsTab: View {
    let model: DeviceModel
    @State private var atMostFive = false
    @State private var records: [OfflineRecord] = []
    @State private var selection: OfflineRecord.ID?
    @State private var busy = false
    @State private var progress: (done: Int, total: Int)?
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("通过 USB 读取机身 data 文件夹中的离线记录，无需进入 U 盘模式。传输期间机身暂停实时读数，请勿拔线。")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Toggle(isOn: $atMostFive) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("我已确认机身 data 文件夹中的文件不超过 5 个")
                    Text("固件 V2.01 的目录回复只能容纳 5 个文件，更多文件会溢出机身内存。隐藏文件也计入，例如在访达中打开过 data 文件夹后留下的 .DS_Store。不确定时，进入 U 盘模式后在终端运行 ls -la /Volumes/RKX3/data 核对；超过时在机身删除，或直接从 RKX3 盘复制记录。")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                Button("读取列表") { Task { await list() } }
                    .disabled(!atMostFive || busy || model.toolsUnavailableReason != nil)
                Button("下载并打开…") { Task { await download() } }
                    .disabled(busy || selected?.canDownload != true || model.toolsUnavailableReason != nil)
                Spacer()
                if let reason = model.toolsUnavailableReason {
                    Text(reason).font(.caption).foregroundStyle(.secondary)
                }
            }
            Table(records, selection: $selection) {
                TableColumn("文件") { Text($0.name).monospaced() }
                TableColumn("间隔") { r in
                    Text(r.canDownload ? intervalText(RykenFile.binIntervalMs(stem: r.stem)) : "—")
                }
                TableColumn("点数") { Text($0.points.formatted()).monospacedDigit() }
                TableColumn("状态") { r in Text(status(r)).foregroundStyle(r.canDownload ? Color.secondary : .orange) }
            }
            HStack {
                if busy {
                    if let progress, progress.total > 0 {
                        ProgressView(value: Double(min(progress.done, progress.total)), total: Double(progress.total)).frame(width: 160)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                if let message { Text(message).font(.callout).foregroundStyle(.secondary) }
            }
            .frame(minHeight: 20)
        }
    }

    private var selected: OfflineRecord? { records.first { $0.id == selection } }

    private func intervalText(_ ms: Int) -> String {
        ms >= 1000 ? String(localized: "\(ms / 1000) 秒") : String(localized: "\(ms) 毫秒")
    }

    private func status(_ r: OfflineRecord) -> String {
        switch r.issue {
        case nil: String(localized: "可下载")
        case .unknownName: String(localized: "非机身记录")
        case .ambiguous: String(localized: "前缀重复")
        case .empty: String(localized: "空文件")
        }
    }

    private func list() async {
        busy = true; message = nil
        defer { busy = false }
        do {
            records = try await model.offlineRecords()
            message = records.isEmpty ? String(localized: "机身没有离线记录。") : nil
        } catch {
            message = error.localizedDescription
        }
    }

    private func download() async {
        guard let record = selected else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = record.name
        panel.allowedContentTypes = [UTType(filenameExtension: "bin") ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        busy = true; message = nil
        progress = (0, record.points)
        defer { busy = false; progress = nil }
        do {
            let data = try await model.download(record) { done in
                Task { @MainActor in progress = (done, record.points) }
            }
            try data.write(to: url, options: .atomic)
            message = String(localized: "已保存 \(url.lastPathComponent)")
            NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, _ in }
        } catch {
            message = error.localizedDescription
        }
    }
}

// MARK: eMarker profiles

private struct MarkerProfilesTab: View {
    let model: DeviceModel
    @State private var profiles: [MarkerProfile]?
    @State private var busy = false
    @State private var message: String?
    @State private var editing: Draft?
    @State private var restoring: [MarkerProfile]?

    struct Draft: Identifiable {
        var slot: Int
        var name = ""
        var words = ["", "", "", ""]
        var id: Int { slot }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("机身“模拟 eMarker”最多保存 5 组档案。未满 5 组时只能追加；满 5 组后可覆盖指定档案。机身没有删除命令，每次写入都会保存到机身。")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("读取档案") { Task { await read() } }
                Button("新建…") { newDraft() }
                    .disabled(profiles == nil || profiles?.count == 5)
                Button("备份…") { backup() }.disabled(profiles?.isEmpty ?? true)
                Button("从备份恢复…") { chooseBackup() }.disabled(profiles == nil)
                Spacer()
                if let reason = model.toolsUnavailableReason {
                    Text(reason).font(.caption).foregroundStyle(.secondary)
                }
            }
            .disabled(busy || model.toolsUnavailableReason != nil)
            Table(profiles ?? []) {
                TableColumn("#") { Text("\($0.slot)").monospacedDigit() }.width(24)
                TableColumn("名称") { Text($0.name) }
                TableColumn("ID Header") { Text(hex($0.words[0])).monospaced() }
                TableColumn("Cert Stat") { Text(hex($0.words[1])).monospaced() }
                TableColumn("Product") { Text(hex($0.words[2])).monospaced() }
                TableColumn("Cable VDO") { Text(hex($0.words[3])).monospaced() }
                TableColumn(String()) { p in
                    Button("覆盖…") { editing = Draft(slot: p.slot, name: p.name, words: p.words.map(hex)) }
                        .disabled(profiles?.count != 5 || busy)
                }.width(60)
            }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                if let message { Text(message).font(.callout).foregroundStyle(.secondary) }
            }
            .frame(minHeight: 20)
        }
        .sheet(item: $editing) { draft in
            ProfileEditor(draft: draft, replacing: profiles?.count == 5) { entry in
                editing = nil
                Task { await save([entry]) }
            } cancel: { editing = nil }
        }
        .confirmationDialog("把备份写入机身？", isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } })) {
            Button("写入 \(restoring?.count ?? 0) 组档案") {
                if let entries = restoring { Task { await save(entries) } }
                restoring = nil
            }
        } message: {
            Text(profiles?.count == 5 ? String(localized: "会按编号覆盖机身上的档案。") : String(localized: "会依次追加到机身。"))
        }
    }

    private func hex(_ w: UInt32) -> String { String(format: "%08X", w) }

    private func newDraft() {
        guard let profiles, profiles.count < 5 else { return }
        editing = Draft(slot: profiles.count + 1)
    }

    private func read() async {
        busy = true; message = nil
        defer { busy = false }
        do {
            let list = try await model.markerProfiles()
            profiles = list
            if list.isEmpty { message = String(localized: "机身没有保存 eMarker 档案。") }
        } catch {
            message = error.localizedDescription
        }
    }

    /// Writes entries one at a time; each write is checked by reading the slots back.
    private func save(_ entries: [MarkerProfile]) async {
        guard var current = profiles else { return }
        busy = true; message = nil
        defer { busy = false }
        do {
            for entry in entries {
                current = try await model.saveProfile(entry, replacing: current)
                profiles = current
            }
            message = String(localized: "已写入并读回确认。")
        } catch {
            message = error.localizedDescription
        }
    }

    private func backup() {
        guard let profiles, let data = try? MarkerProfile.backup(profiles) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "RK-X3 eMarker.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try data.write(to: url, options: .atomic) } catch { message = error.localizedDescription }
    }

    /// A backup can go to an empty tester (appended in order) or to a full one
    /// (overwritten slot by slot). Appending to a partly filled tester would
    /// shift the slots, so it is refused.
    private func chooseBackup() {
        guard let current = profiles else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let entries = try MarkerProfile.restore(Data(contentsOf: url))
            guard !entries.isEmpty, current.isEmpty || current.count == 5 else {
                message = String(localized: "机身已有部分档案。只能恢复到空机身，或覆盖已满 5 组的机身。")
                return
            }
            restoring = entries
        } catch {
            message = error.localizedDescription
        }
    }
}

private struct ProfileEditor: View {
    @State var draft: MarkerProfilesTab.Draft
    let replacing: Bool
    let save: (MarkerProfile) -> Void
    let cancel: () -> Void
    @State private var confirmed = false

    private let labels = ["ID Header", "Cert Stat", "Product", "Cable VDO"]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(replacing ? "覆盖档案 \(draft.slot)" : "追加档案 \(draft.slot)").font(.headline)
            Form {
                TextField("名称", text: $draft.name, prompt: Text("1–19 个 ASCII 字符"))
                ForEach(0..<4, id: \.self) { i in
                    TextField(labels[i], text: $draft.words[i], prompt: Text("8 位十六进制"))
                        .monospaced()
                }
            }
            Toggle("我了解写入会立即保存到机身，且无法删除", isOn: $confirmed)
            HStack {
                Spacer()
                Button("取消", role: .cancel, action: cancel)
                Button("写入") { if let entry { save(entry) } }
                    .buttonStyle(.borderedProminent)
                    .disabled(entry == nil || !confirmed)
            }
        }
        .padding(20)
        .frame(width: 400)
    }

    private var entry: MarkerProfile? {
        let words = draft.words.compactMap { w -> UInt32? in
            let t = w.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "0x", with: "", options: .caseInsensitive)
            return t.count <= 8 ? UInt32(t, radix: 16) : nil
        }
        guard words.count == 4 else { return nil }
        return try? MarkerProfile(slot: draft.slot, name: draft.name, words: words)
    }
}
