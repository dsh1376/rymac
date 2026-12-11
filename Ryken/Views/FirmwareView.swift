import SwiftUI
import UniformTypeIdentifiers
import RykenFirmware

/// Firmware update over the tester's USB-disk mode (RK-X3 / RK-X3Pro).
struct FirmwareView: View {
    let manager: DeviceManager
    /// usbSerial of the tester to switch into upgrade mode; nil when it is
    /// already in USB-disk mode.
    @State private var target: String?
    @State private var file: URL?
    @State private var firmware: Data?
    @State private var choosingFile = false
    @State private var acceptedRisk = false
    @State private var step: FirmwareUpdater.Step?
    @State private var failure: String?
    @State private var running = false
    @State private var volumePresent = false

    private let updater = FirmwareUpdater()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title2).foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 4) {
                    Text("刷写固件有变砖风险").font(.headline)
                    Text("写入时断电或拔线会让测试仪无法启动，需按住返回键重新上电进入 U 盘模式恢复。此流程尚未在实机上验证。")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(20)

            Form {
                Section("1  目标设备") {
                    Picker("设备", selection: $target) {
                        ForEach(manager.devices.filter(\.isOnline)) { Text($0.title).tag(Optional($0.id)) }
                        Text("已处于 U 盘模式").tag(String?.none)
                    }
                    if target == nil {
                        LabeledContent("RKX3IAP 盘") {
                            Label(volumePresent ? String(localized: "已检测到") : String(localized: "未检测到"),
                                  systemImage: volumePresent ? "checkmark.circle.fill" : "circle.dashed")
                                .foregroundStyle(volumePresent ? .green : .secondary)
                        }
                    }
                }
                Section("2  固件文件") {
                    LabeledContent {
                        Button("选择…") { choosingFile = true }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(file?.lastPathComponent ?? String(localized: "未选择"))
                            if let firmware {
                                Text("\(firmware.count.formatted()) 字节").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                    }
                }
                Section("3  确认") {
                    Toggle("我了解风险，设备损坏的后果由我承担", isOn: $acceptedRisk)
                }
            }
            .formStyle(.grouped)
            .disabled(running)
            .scrollDisabled(true)
            .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                if let failure {
                    Label(failure, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let step {
                    if running { ProgressView().controlSize(.small) }
                    Text(describe(step)).foregroundStyle(step == .done ? .green : .secondary)
                }
                Spacer()
                Button("开始更新") { Task { await run() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(!acceptedRisk || firmware == nil || running)
            }
            .font(.callout)
            .padding(.horizontal, 20).padding(.bottom, 20).padding(.top, 4)
        }
        .frame(width: 500)
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.data]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            file = url
            firmware = try? Data(contentsOf: url)
            if firmware?.isEmpty ?? true { failure = String(localized: "无法读取固件文件"); firmware = nil } else { failure = nil }
        }
        // A tester that went offline, for example into USB-disk mode, can no
        // longer be switched: continue with the mounted disk instead.
        .onChange(of: manager.devices.filter(\.isOnline).map(\.id)) { _, online in
            if let target, !online.contains(target) { self.target = nil }
        }
        .task {
            target = manager.devices.first(where: \.isOnline)?.id
            while !Task.isCancelled {
                volumePresent = !updater.upgradeVolumes().isEmpty
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func run() async {
        guard let firmware, acceptedRisk, !running else { return }
        running = true
        failure = nil
        defer { running = false }
        let upgradeTarget: FirmwareUpdater.Target
        if let target {
            guard let model = manager.device(target), model.isOnline, let location = model.info.usbLocationID else {
                failure = FirmwareUpdater.Failure.targetChanged.description
                return
            }
            let existing = Set(updater.upgradeVolumes().map(\.mediaID))
            upgradeTarget = .newUSBVolume(locationID: location, excluding: existing)
            do { try await model.enterUpgradeMode() } catch {
                failure = String(localized: "无法让设备进入升级模式: \(error.localizedDescription)")
                return
            }
        } else {
            upgradeTarget = .alreadyMounted
        }
        do {
            try await updater.install(firmware, target: upgradeTarget) { s in Task { @MainActor in step = s } }
            step = .done
        } catch {
            failure = error.description
        }
    }

    private func describe(_ s: FirmwareUpdater.Step) -> String {
        switch s {
        case .findingVolume: String(localized: "等待 RKX3IAP 盘出现…")
        case .waitingForReady: String(localized: "等待设备就绪（Ready.TXT）…")
        case .writing: String(localized: "写入 RKX3.bin…")
        case .waitingForRestart: String(localized: "等待设备刷写并重启…")
        case .done: String(localized: "完成：设备已重启。")
        }
    }
}
