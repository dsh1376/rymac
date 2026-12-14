import AppKit
import SwiftUI

@main
struct RykenApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @AppStorage("showMenuBarExtra") private var showMenuBarExtra = true

    var body: some Scene {
        WindowGroup("RyMac", id: "main") {
            MainView(manager: appDelegate.manager)
        }
        .defaultSize(width: 860, height: 560)

        WindowGroup("设备", id: "device", for: String.self) { $serial in
            if let model = appDelegate.manager.device(serial) {
                DeviceView(model: model, manager: appDelegate.manager)
            } else {
                ContentUnavailableView("设备已拔出", systemImage: "cable.connector.slash")
            }
        }

        DocumentGroup(viewing: RykenDocument.self) { file in
            DocumentView(document: file.document, fileURL: file.fileURL)
        }

        MenuBarExtra(isInserted: $showMenuBarExtra) {
            MenuBarContent(manager: appDelegate.manager)
        } label: {
            MenuBarLabel(manager: appDelegate.manager)
        }
        .menuBarExtraStyle(.window)

        WindowGroup("设备工具", id: "tools", for: String.self) { $serial in
            if let model = appDelegate.manager.device(serial) {
                DeviceToolsView(model: model)
            } else {
                ContentUnavailableView("设备已拔出", systemImage: "cable.connector.slash")
            }
        }

        Window("机身外观", id: "appearance") {
            DeviceAppearanceView()
        }

        Window("固件更新", id: "firmware") {
            FirmwareView(manager: appDelegate.manager)
        }
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(after: .appSettings) {
                FirmwareMenuItem()
            }
        }

        Settings {
            SettingsView(manager: appDelegate.manager)
        }
    }
}

/// Owns the device manager so quitting can end every session first.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let manager = DeviceManager()

    func applicationDidFinishLaunching(_ notification: Notification) {
        manager.start()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await manager.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// The menu bar item keeps the app useful with no window open.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

private struct FirmwareMenuItem: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("机身外观…") { openWindow(id: "appearance") }
        Button("固件更新…") { openWindow(id: "firmware") }
    }
}
