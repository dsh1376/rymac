import AppKit
import SwiftUI

struct SettingsView: View {
    @Bindable var manager: DeviceManager
    @AppStorage("showMenuBarExtra") private var showMenuBarExtra = true
    @AppStorage("readoutStyle") private var readoutStyle = ReadoutStyle.standard.rawValue
    @State private var language = AppLanguage.saved

    var body: some View {
        Form {
            Toggle("插入设备时自动连接", isOn: $manager.autoConnect)
            Toggle("在菜单栏显示实时读数", isOn: $showMenuBarExtra)
            Picker("读数样式", selection: ReadoutStyle.selection(for: $readoutStyle)) {
                ForEach(ReadoutStyle.allCases) { Text($0.label).tag($0) }
            }
            Section {
                Picker("语言", selection: $language) {
                    ForEach(AppLanguage.allCases) { Text($0.label).tag($0) }
                }
                .onChange(of: language) { _, new in new.save() }
                if language != AppLanguage.atLaunch {
                    HStack {
                        Text("重新启动 RyMac 后生效").foregroundStyle(.secondary)
                        Spacer()
                        Button("立即重新启动") { AppLanguage.relaunch() }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 380)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Interface language for RyMac only. Stored as `AppleLanguages` in the app's own
/// defaults, the key macOS reads at launch; `.system` removes it to follow macOS.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case simplifiedChinese = "zh-Hans"
    case english = "en"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: String(localized: "跟随系统")
        // Each language is named in itself, so it stays readable whichever one is active.
        case .simplifiedChinese: "简体中文"
        case .english: "English"
        }
    }

    private static let key = "AppleLanguages"

    /// The choice stored in the app's own domain (not the global language list).
    static var saved: AppLanguage {
        guard let id = Bundle.main.bundleIdentifier,
              let first = (UserDefaults.standard.persistentDomain(forName: id)?[key] as? [String])?.first
        else { return .system }
        return AppLanguage(rawValue: first) ?? .system
    }

    /// The choice in effect for this run; the interface changes only after a relaunch.
    static let atLaunch = saved

    func save() {
        if self == .system {
            UserDefaults.standard.removeObject(forKey: Self.key)
        } else {
            UserDefaults.standard.set([rawValue], forKey: Self.key)
        }
    }

    /// Quits normally, so every device session ends cleanly, and opens the app again
    /// once this process has exited and released the tester.
    @MainActor static func relaunch() {
        let pid = ProcessInfo.processInfo.processIdentifier
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\"",
                          Bundle.main.bundlePath]
        do {
            try task.run()
        } catch {
            let alert = NSAlert(error: error)
            alert.messageText = String(localized: "无法自动重新启动")
            alert.informativeText = String(localized: "请手动退出 RyMac 后再打开。")
            alert.runModal()
            return
        }
        NSApp.terminate(nil)
    }
}
