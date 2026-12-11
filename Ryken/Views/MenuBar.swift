import AppKit
import SwiftUI
import RykenData

/// Stacked live readings of the first online tester, or an icon.
struct MenuBarLabel: View {
    let manager: DeviceManager
    @State private var rows: [String]?

    var body: some View {
        Group {
            if let rows {
                Image(nsImage: Self.readoutImage(rows))
            } else {
                Image(systemName: "bolt.horizontal.circle")
            }
        }
        .task {
            while !Task.isCancelled {
                rows = manager.primary?.snapshot.latest.map {
                    [Self.formatted($0.voltage, unit: "V"),
                     Self.formatted($0.current, unit: "A"),
                     Self.formatted($0.power, unit: "W")]
                }
                try? await Task.sleep(for: SlowReading.interval)
            }
        }
    }

    private static func formatted(_ value: Float, unit: String) -> String {
        let decimal = String(format: "%.2F", value)
        return (decimal.count <= 8 ? decimal : String(format: "%.2G", value)) + unit
    }

    private static func readoutImage(_ rows: [String]) -> NSImage {
        // MenuBarExtra can display the entire stack as a single template image.
        let image = NSImage(size: NSSize(width: 51, height: 22), flipped: true) { rect in
            let font = NSFont.monospacedSystemFont(ofSize: 8.5, weight: .semibold)
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
            for (index, row) in rows.enumerated() {
                let text = NSAttributedString(string: row, attributes: attributes)
                let origin = NSPoint(
                    x: rect.maxX - 2 - text.size().width,
                    y: rect.minY - 1 + CGFloat(index) * 7
                )
                text.draw(at: origin)
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = rows.joined(separator: ", ")
        return image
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
                Button("打开 RyMac") { activate(); openWindow(id: "main") }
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
