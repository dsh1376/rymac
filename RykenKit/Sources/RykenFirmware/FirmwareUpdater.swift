import Foundation

/// USB-disk firmware update of the RK-X3 / RK-X3Pro, ported from the Tauri
/// port's `importer.rs::update_firmware`:
///
/// 1. The host sends `AA 04 01`; the tester restarts as a USB disk `RKX3IAP`.
/// 2. Wait for the volume (30 s), then for its `Ready.TXT` (15 s).
/// 3. Delete `.bin` files in the volume root, write the firmware as `RKX3.bin`
///    (the IAP loader reads `0:/RKX3.bin`), and check the written size.
/// 4. Wait for the tester to flash, reboot and unmount the volume (90 s).
///
/// Not verified on hardware: flashing can brick the tester. The app asks for
/// explicit confirmation first.
public struct FirmwareUpdater: Sendable {
    public enum Step: Equatable, Sendable {
        case findingVolume
        case waitingForReady
        case cleaning
        case writing
        case waitingForRestart
        case done
    }

    public enum Failure: Error, Equatable, CustomStringConvertible {
        case emptyFirmware
        case volumeNotFound
        case writeFailed(String)
        case sizeMismatch(expected: Int, actual: Int)
        case restartTimeout

        public var description: String {
            switch self {
            case .emptyFirmware: String(localized: "固件数据为空", bundle: .module)
            case .volumeNotFound: String(localized: "未找到 RKX3IAP 盘。请按住返回键重新上电，进入 U 盘模式后重试。", bundle: .module)
            case .writeFailed(let e): String(localized: "写入固件失败: \(e)", bundle: .module)
            case .sizeMismatch(let e, let a): String(localized: "文件大小不匹配: 期望 \(e)，实际 \(a)", bundle: .module)
            case .restartTimeout: String(localized: "固件已写入，但设备 90 秒内未重启。请检查设备状态。", bundle: .module)
            }
        }
    }

    public static let volumeName = "RKX3IAP"
    public static let firmwareName = "RKX3.bin"

    /// Folder that holds mounted volumes; `/Volumes` except in tests.
    public var volumesDirectory: URL
    public var volumeTimeout: Duration
    public var readyTimeout: Duration
    public var restartTimeout: Duration
    public var pollInterval: Duration

    public init(volumesDirectory: URL = URL(fileURLWithPath: "/Volumes"), volumeTimeout: Duration = .seconds(30),
                readyTimeout: Duration = .seconds(15), restartTimeout: Duration = .seconds(90),
                pollInterval: Duration = .milliseconds(300)) {
        self.volumesDirectory = volumesDirectory
        self.volumeTimeout = volumeTimeout
        self.readyTimeout = readyTimeout
        self.restartTimeout = restartTimeout
        self.pollInterval = pollInterval
    }

    /// The mounted IAP volume, if any. Matches names containing `RKX3IAP`
    /// (case-insensitive), as the port does, so `RKX3IAP 1` also counts.
    public func iapVolume() -> URL? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: volumesDirectory.path)) ?? []
        return names.sorted().first { $0.uppercased().contains(Self.volumeName) }
            .map { volumesDirectory.appendingPathComponent($0, isDirectory: true) }
    }

    /// Runs steps 2–4. Call after the tester was told to enter upgrade mode
    /// (or the user put it in USB-disk mode by hand).
    public func install(_ firmware: Data, progress: @Sendable (Step) -> Void) async throws(Failure) {
        guard !firmware.isEmpty else { throw .emptyFirmware }
        let fm = FileManager.default

        progress(.findingVolume)
        guard let volume = await poll(volumeTimeout, { iapVolume() }) else { throw .volumeNotFound }

        progress(.waitingForReady)
        // Some firmware creates Ready.TXT while the volume is still mounting;
        // continue after the timeout as the port does.
        _ = await poll(readyTimeout) { fm.fileExists(atPath: volume.appendingPathComponent("Ready.TXT").path) ? true : nil }

        progress(.cleaning)
        for name in (try? fm.contentsOfDirectory(atPath: volume.path)) ?? [] where (name as NSString).pathExtension.lowercased() == "bin" {
            try? fm.removeItem(at: volume.appendingPathComponent(name))
        }

        progress(.writing)
        let target = volume.appendingPathComponent(Self.firmwareName)
        do { try firmware.write(to: target) } catch { throw .writeFailed(error.localizedDescription) }
        let size = (try? fm.attributesOfItem(atPath: target.path)[.size] as? Int) ?? -1
        guard size == firmware.count else { throw .sizeMismatch(expected: firmware.count, actual: size) }

        progress(.waitingForRestart)
        guard await poll(restartTimeout, { fm.fileExists(atPath: volume.path) ? nil : true }) != nil else { throw .restartTimeout }
        progress(.done)
    }

    /// Calls `check` every `pollInterval` until it returns a value or `timeout` passes.
    private func poll<T>(_ timeout: Duration, _ check: () -> T?) async -> T? {
        let deadline = ContinuousClock.now + timeout
        while true {
            if let v = check() { return v }
            if ContinuousClock.now >= deadline || Task.isCancelled { return nil }
            try? await Task.sleep(for: pollInterval)
        }
    }
}
