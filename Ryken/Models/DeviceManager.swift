import Foundation
import Observation
import RykenDevice

/// All testers that are plugged in, kept current by `TesterMonitor`.
@MainActor @Observable
final class DeviceManager {
    private(set) var devices: [DeviceModel] = []
    /// Connect a tester as soon as it is plugged in.
    var autoConnect: Bool {
        didSet { UserDefaults.standard.set(autoConnect, forKey: "autoConnect") }
    }

    @ObservationIgnored private var monitor: TesterMonitor?
    @ObservationIgnored private var watcher: Task<Void, Never>?

    init() {
        autoConnect = UserDefaults.standard.object(forKey: "autoConnect") as? Bool ?? true
    }

    func device(_ id: String?) -> DeviceModel? { devices.first { $0.id == id } }

    /// The device the menu bar shows: the first one online.
    var primary: DeviceModel? { devices.first { $0.isOnline } }

    func start() {
        guard monitor == nil else { return }
        let monitor = TesterMonitor()
        self.monitor = monitor
        watcher = Task { [weak self] in
            for await testers in monitor.updates { self?.update(testers) }
        }
    }

    private func update(_ testers: [TesterInfo]) {
        let present = Set(testers.map(\.usbSerial))
        for model in devices where !present.contains(model.id) && model.phase != .removed {
            model.markRemoved()
        }
        // Unplugged testers stay listed while they hold an unexported
        // recording or capture; `forget` drops them.
        devices.removeAll { !present.contains($0.id) && !$0.holdsData }
        for info in testers {
            if let model = devices.first(where: { $0.id == info.usbSerial }) {
                // The monitor can deliver a new USB instance before the app
                // has seen a snapshot without the previous instance.
                if model.phase != .removed, info.registryID != 0, model.info.registryID != info.registryID {
                    model.markRemoved()
                }
                guard model.phase == .removed else { continue }
                model.revive(info)
                if autoConnect { Task { await model.connect() } }
            } else {
                let model = DeviceModel(info: info)
                model.onStateChange = { [weak self] in self?.updateActivity() }
                devices.append(model)
                if autoConnect { Task { await model.connect() } }
            }
        }
        updateActivity()
    }

    /// Removes an unplugged tester and its kept data from the list.
    func forget(_ model: DeviceModel) {
        guard model.phase == .removed else { return }
        devices.removeAll { $0 === model }
    }

    // MARK: App Nap and sleep

    @ObservationIgnored private var activity: NSObjectProtocol?
    @ObservationIgnored private var activityOptions: ProcessInfo.ActivityOptions = []

    /// Keeps heartbeats on time while a tester is connected (App Nap would
    /// throttle timers once all windows are closed), and keeps the Mac awake
    /// while recording. Called on device changes and by `DeviceModel`.
    func updateActivity() {
        var options: ProcessInfo.ActivityOptions = []
        // `.userInitiated` would also block idle sleep; only recording should.
        if devices.contains(where: { $0.isOnline || $0.phase == .connecting }) { options.insert(.userInitiatedAllowingIdleSystemSleep) }
        if devices.contains(where: { $0.isRecording || $0.isCapturingProtocol }) { options.insert(.idleSystemSleepDisabled) }
        guard options != activityOptions else { return }
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = options.isEmpty ? nil : ProcessInfo.processInfo.beginActivity(options: options, reason: "RK-X3 连接中")
        activityOptions = options
    }

    /// Ends every session so each tester gets `AA 05 01`. Call before quitting.
    func shutdown() async {
        watcher?.cancel()
        monitor?.stop()
        for model in devices { await model.disconnect() }
        updateActivity()
    }
}
