import AppKit
import SwiftUI
import RykenData

/// Menu bar title: live V and A of the first online tester, or an icon.
struct MenuBarLabel: View {
    let manager: DeviceManager
    /// Refreshed at `SlowReading.interval`: the menu bar is read, not watched.
    @State private var text: String?

    var body: some View {
        Group {
            if let text {
                Text(text).monospacedDigit()
            } else {
                Image(systemName: "bolt.horizontal.circle")
            }
        }
        .task {
            while !Task.isCancelled {
                text = manager.primary?.snapshot.latest.map { String(format: "%.2fV %.2fA", $0.voltage, $0.current) }
                try? await Task.sleep(for: SlowReading.interval)
            }
        }
    }
}

/// Menu bar panel: one compact instrument row per tester.
struct MenuBarContent: View {
    let manager: DeviceManager
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if manager.devices.isEmpty {
                Label("未发现设备", systemImage: "cable.connector")
                    .foregroundStyle(.secondary)
                    .padding(14)
            }
            ForEach(manager.devices) { model in
                Button { open(model) } label: { MenuBarDevice(model: model) }
                    .buttonStyle(PressableStyle())
                    .help("打开设备窗口")
                Divider()
            }
            HStack {
                Button("打开 RYKEN") { activate(); openWindow(id: "main") }
                Spacer()
                Button("退出") { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 14).padding(.vertical, 10)
        }
        .frame(width: 300)
    }

    private func open(_ model: DeviceModel) {
        activate()
        openWindow(id: "device", value: model.id)
    }

    private func activate() { NSApp.activate(ignoringOtherApps: true) }
}

private struct MenuBarDevice: View {
    let model: DeviceModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                StatusDot(model: model, showsText: false)
                Text(model.title).font(.subheadline.weight(.semibold))
                Spacer()
                Text(StatusDot.describe(model).0).font(.caption).foregroundStyle(.secondary)
            }
            if let r = model.snapshot.latest, model.isOnline {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    value(.voltage, r.voltage, "V")
                    value(.current, r.current, "A")
                    value(.power, r.power, "W")
                }
                if let s = model.snapshot.recording {
                    HStack(spacing: 12) {
                        Text(Fmt.elapsed(s.elapsedMs))
                        Text(Fmt.ampHours(s.charge))
                        Text(Fmt.wattHours(s.energy))
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Theme.record)
                }
            }
        }
        .padding(14)
        .contentShape(Rectangle())
    }

    private func value(_ c: Channel, _ v: Float, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Circle().fill(c.color).frame(width: 5, height: 5)
                Text(c.label).font(.caption2).foregroundStyle(.secondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(String(format: v >= 100 ? "%.1f" : "%.3f", v))
                    .font(.system(size: 20, weight: .light)).monospacedDigit()
                Text(unit).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
