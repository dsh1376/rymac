import SwiftUI

struct SettingsView: View {
    @Bindable var manager: DeviceManager
    @AppStorage("showMenuBarExtra") private var showMenuBarExtra = true
    @AppStorage("readoutStyle") private var readoutStyle = ReadoutStyle.standard.rawValue

    var body: some View {
        Form {
            Toggle("插入设备时自动连接", isOn: $manager.autoConnect)
            Toggle("在菜单栏显示实时读数", isOn: $showMenuBarExtra)
            Picker("读数样式", selection: $readoutStyle) {
                ForEach(ReadoutStyle.allCases) { Text($0.label).tag($0.rawValue) }
            }
        }
        .formStyle(.grouped)
        .frame(width: 380)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
    }
}
