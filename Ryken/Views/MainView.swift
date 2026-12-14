import SwiftUI

/// Main window. One tester: the instrument fills the window, no sidebar to
/// hide. Several: a sidebar to pick one.
struct MainView: View {
    let manager: DeviceManager
    @State private var selection: String?

    var body: some View {
        Group {
            if manager.devices.count > 1 {
                NavigationSplitView {
                    DeviceList(manager: manager, selection: $selection)
                } detail: {
                    if let model = manager.device(selection) { DeviceView(model: model, manager: manager) } else { Waiting() }
                }
            } else if let model = manager.devices.first {
                DeviceView(model: model, manager: manager)
            } else {
                Waiting()
            }
        }
        .onChange(of: manager.devices.map(\.id), initial: true) { _, ids in
            if selection == nil || !ids.contains(selection!) { selection = ids.first }
        }
    }
}

private struct Waiting: View {
    var body: some View {
        ContentUnavailableView {
            Label("等待 RK-X3", systemImage: "cable.connector")
        } description: {
            Text("用 USB 连接测试仪，插入后自动连接。")
        }
        .frame(minWidth: 760, minHeight: 520)
        .navigationTitle("RyMac")
    }
}

private struct DeviceList: View {
    let manager: DeviceManager
    @Binding var selection: String?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        List(selection: $selection) {
            Section("设备") {
                ForEach(manager.devices) { model in
                    DeviceRow(model: model)
                        .tag(model.id)
                        .contextMenu {
                            Button("在新窗口中打开") { openWindow(id: "device", value: model.id) }
                            Button("设备工具…") { openWindow(id: "tools", value: model.id) }
                            if model.isOnline {
                                Button("断开连接") { Task { await model.disconnect() } }
                            } else if model.phase == .removed {
                                Button("移除") { manager.forget(model) }
                            } else {
                                Button("连接") { Task { await model.connect() } }
                            }
                        }
                }
            }
        }
        .navigationSplitViewColumnWidth(min: 200, ideal: 220)
    }
}

private struct DeviceRow: View {
    let model: DeviceModel

    var body: some View {
        HStack(spacing: 8) {
            StatusDot(model: model, showsText: false)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.title).lineLimit(1)
                Group {
                    if let r = model.snapshot.latest, model.isOnline {
                        Text("\(Fmt.volts(r.voltage))  \(Fmt.amps(r.current))").monospacedDigit()
                    } else {
                        Text(StatusDot.describe(model).0)
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
