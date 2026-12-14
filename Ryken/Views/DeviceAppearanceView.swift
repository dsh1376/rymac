import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import RykenFirmware

/// Edits the tester's colors, boot logo and protocol background on the RKX3
/// resource disk. Changes are written only when the user clicks a write button.
struct DeviceAppearanceView: View {
    private let disk = ResourceDisk()
    @State private var volumes: [ResourceDisk.Volume] = []
    @State private var volumeID: UInt64?
    @State private var theme: DeviceTheme?
    @State private var original: DeviceTheme?
    @State private var images: [DeviceResource: RGB565Image] = [:]
    @State private var pending: [DeviceResource: RGB565Image] = [:]
    @State private var message: String?
    @State private var failed = false

    static var backupDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("RyMac/Resource Backups", isDirectory: true)
    }

    private var volume: ResourceDisk.Volume? { volumes.first { $0.id == volumeID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                diskSection
                if volume != nil {
                    themeSection
                    imageSection(.bootLogo, title: "开机图片")
                    imageSection(.protocolBackground, title: "协议页背景")
                }
            }
            .formStyle(.grouped)
            HStack(spacing: 10) {
                if let message {
                    Label(message, systemImage: failed ? "xmark.octagon.fill" : "checkmark.circle.fill")
                        .foregroundStyle(failed ? .red : .green)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("备份文件夹") { reveal(Self.backupDirectory) }
                if let volume {
                    Button("推出资源盘") { Task { await eject(volume) } }
                }
            }
            .font(.callout)
            .padding(.horizontal, 20).padding(.bottom, 16)
        }
        .frame(minWidth: 560, idealWidth: 600, minHeight: 600)
        .task {
            while !Task.isCancelled {
                let found = disk.resourceVolumes()
                if found != volumes {
                    volumes = found
                    if volume == nil { volumeID = found.first?.id }
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onChange(of: volumeID) { load() }
    }

    // MARK: Sections

    @ViewBuilder private var diskSection: some View {
        Section {
            if volumes.isEmpty {
                Label("未检测到 RKX3 资源盘", systemImage: "externaldrive.badge.xmark").foregroundStyle(.secondary)
                Text("断开 RyMac 与测试仪的连接，按住测试仪的返回键，再把数据线插入测试仪的 HID 接口。进入 U 盘模式后屏幕熄灭，Mac 上出现 RKX3 盘。")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Picker("资源盘", selection: $volumeID) {
                    ForEach(volumes) { Text($0.name).tag(Optional($0.id)) }
                }
                if let volume, !volume.hasExpectedName {
                    Label("卷名不是 RKX3。请确认它是测试仪的资源盘。", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
        } header: {
            Text("RKX3 资源盘")
        } footer: {
            Text("RyMac 只写 main/color.txt、logo/logo.bmp 和 main/chpro.bmp，写前把原文件备份到本机。写完请先推出资源盘再拔线，重新上电后生效。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var themeSection: some View {
        Section {
            if let theme {
                ThemePreview(theme: theme)
                    .frame(maxWidth: .infinity)
                ForEach(DeviceTheme.Key.allCases) { key in
                    ColorPicker(label(key), selection: binding(key), supportsOpacity: false)
                }
                HStack {
                    Button("恢复出厂配色") {
                        for (key, value) in DeviceTheme.factory { self.theme?[key] = value }
                    }
                    Spacer()
                    Button("写入配色") { write(.theme, theme.data) }
                        .buttonStyle(.borderedProminent)
                        .disabled(theme.data == original?.data)
                }
            } else {
                Text("无法读取 main/color.txt。").foregroundStyle(.secondary)
            }
        } header: {
            Text("主页与大字页配色")
        }
    }

    @ViewBuilder private func imageSection(_ resource: DeviceResource, title: LocalizedStringKey) -> some View {
        Section {
            HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 4) {
                    screen(images[resource])
                    Text("机身当前").font(.caption).foregroundStyle(.secondary)
                }
                if let new = pending[resource] {
                    VStack(spacing: 4) {
                        screen(new)
                        Text("待写入").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 8) {
                    Button("选择图片…") { choose(for: resource) }
                    Button("导出当前…") { export(resource) }.disabled(images[resource] == nil)
                    if let new = pending[resource] {
                        Button("写入") { write(resource, new.bmp()) }.buttonStyle(.borderedProminent)
                        Button("放弃") { pending[resource] = nil }
                    }
                }
            }
        } header: {
            Text(title)
        } footer: {
            Text("任意图片会缩放填满 240×240 并居中裁切，转换为 RGB565。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func screen(_ image: RGB565Image?) -> some View {
        Group {
            if let image {
                Image(decorative: image.cgImage(), scale: 1).interpolation(.none).resizable()
            } else {
                Color.secondary.opacity(0.15).overlay(Text("无").foregroundStyle(.secondary))
            }
        }
        .frame(width: 120, height: 120)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func label(_ key: DeviceTheme.Key) -> String {
        switch key {
        case .voltageText: String(localized: "电压数值")
        case .currentText: String(localized: "电流数值")
        case .powerText: String(localized: "功率数值")
        case .voltageBackground: String(localized: "电压背景")
        case .currentBackground: String(localized: "电流背景")
        case .powerBackground: String(localized: "功率背景")
        case .protocolText1: String(localized: "协议文本 1")
        case .protocolText2: String(localized: "协议文本 2")
        }
    }

    private func binding(_ key: DeviceTheme.Key) -> Binding<Color> {
        Binding {
            Color(rgb: theme?[key] ?? 0)
        } set: { color in
            theme?[key] = color.rgb
        }
    }

    // MARK: Disk operations

    private func load() {
        theme = nil; original = nil; images = [:]; pending = [:]
        // Keep the last result when the disk goes away, so "ejected" stays visible.
        guard let volume else { return }
        message = nil
        if let data = try? disk.read(.theme, from: volume), let t = try? DeviceTheme(data: data) {
            theme = t; original = t
        }
        for resource in [DeviceResource.bootLogo, .protocolBackground] {
            if let data = try? disk.read(resource, from: volume) { images[resource] = try? RGB565Image(bmp: data) }
        }
    }

    private func write(_ resource: DeviceResource, _ data: Data) {
        guard let volume else { return }
        do {
            try disk.write(data, as: resource, to: volume, backupDirectory: Self.backupDirectory)
            failed = false
            message = String(localized: "已写入 \(resource.rawValue)，原文件已备份。推出资源盘并重新上电后生效。")
            switch resource {
            case .theme: original = theme
            case .bootLogo, .protocolBackground:
                images[resource] = pending[resource]
                pending[resource] = nil
            }
        } catch {
            failed = true
            message = error.description
        }
    }

    private func choose(for resource: DeviceResource) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if url.pathExtension.lowercased() == "bmp", let data = try? Data(contentsOf: url), let exact = try? RGB565Image(bmp: data) {
            pending[resource] = exact
            return
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            failed = true
            message = String(localized: "无法读取这张图片。")
            return
        }
        pending[resource] = RGB565Image(filling: image)
    }

    private func export(_ resource: DeviceResource) {
        guard let image = images[resource] else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (resource.rawValue as NSString).lastPathComponent
        panel.allowedContentTypes = [.bmp]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try image.bmp().write(to: url, options: .atomic) } catch {
            failed = true
            message = error.localizedDescription
        }
    }

    private func reveal(_ url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func eject(_ volume: ResourceDisk.Volume) async {
        do {
            try await disk.unmount(volume)
            volumes = []
            volumeID = nil
            failed = false
            message = String(localized: "资源盘已推出，可以拔线。")
        } catch {
            failed = true
            message = error.description
        }
    }
}

/// The main page's three readout tiles and a protocol line, in the theme's colors.
private struct ThemePreview: View {
    let theme: DeviceTheme

    var body: some View {
        VStack(spacing: 4) {
            tile("20.012", "V", text: .voltageText, background: .voltageBackground)
            tile("3.214", "A", text: .currentText, background: .currentBackground)
            tile("64.32", "W", text: .powerText, background: .powerBackground)
            HStack {
                Text(verbatim: "PD3.1").foregroundStyle(Color(rgb: theme[.protocolText1]))
                Spacer()
                Text(verbatim: "PPS 3.3–21V").foregroundStyle(Color(rgb: theme[.protocolText2]))
            }
            .font(.system(size: 13, weight: .medium, design: .monospaced))
            .padding(.horizontal, 8)
        }
        .padding(8)
        .frame(width: 240, height: 240)
        .background(.black, in: RoundedRectangle(cornerRadius: 8))
    }

    private func tile(_ value: String, _ unit: String, text: DeviceTheme.Key, background: DeviceTheme.Key) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(value).font(.system(size: 34, weight: .semibold, design: .monospaced))
            Spacer()
            Text(unit).font(.system(size: 20, weight: .semibold))
        }
        .foregroundStyle(Color(rgb: theme[text]))
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(rgb: theme[background]), in: RoundedRectangle(cornerRadius: 6))
    }
}

private extension Color {
    init(rgb: UInt32) {
        self.init(.sRGB, red: Double(rgb >> 16 & 0xFF) / 255, green: Double(rgb >> 8 & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255)
    }

    var rgb: UInt32 {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return 0 }
        func byte(_ v: CGFloat) -> UInt32 { UInt32((min(max(v, 0), 1) * 255).rounded()) }
        return byte(c.redComponent) << 16 | byte(c.greenComponent) << 8 | byte(c.blueComponent)
    }
}
