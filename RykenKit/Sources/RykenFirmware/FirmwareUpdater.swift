import Foundation
import DiskArbitration
import IOKit
import RykenDevice

/// USB-disk firmware update of the RK-X3 / RK-X3Pro, ported from the Tauri
/// port's `importer.rs::update_firmware`:
///
/// 1. The host sends `AA 04 01`; the tester restarts as a USB disk `RKX3IAP`.
/// 2. Wait for the volume (30 s), then for its `Ready.TXT` (15 s).
/// 3. Verify the target, delete `.bin` files in the volume root, write the
///    firmware as `RKX3.bin` (the IAP loader reads `0:/RKX3.bin`), and check
///    the written size.
/// 4. Wait for the tester to flash, reboot and unmount the volume (90 s).
///
/// Not verified on hardware: flashing can brick the tester. The app asks for
/// explicit confirmation first.
public struct FirmwareUpdater: Sendable {
    public enum Step: Equatable, Sendable {
        case findingVolume
        case waitingForReady
        case writing
        case waitingForRestart
        case done
    }

    public enum Failure: Error, Equatable, CustomStringConvertible {
        case emptyFirmware
        case volumeNotFound
        case ambiguousVolume
        case targetChanged
        case notReady
        case cancelled
        case writeFailed(String)
        case sizeMismatch(expected: Int, actual: Int)
        case restartTimeout

        public var description: String {
            switch self {
            case .emptyFirmware: String(localized: "固件数据为空", bundle: .module)
            case .volumeNotFound: String(localized: "未找到 RKX3IAP 盘。请按住返回键重新上电，进入 U 盘模式后重试。", bundle: .module)
            case .ambiguousVolume: String(localized: "检测到多个升级盘，请只连接要更新的测试仪。", bundle: .module)
            case .targetChanged: String(localized: "无法确认升级盘仍属于所选测试仪。", bundle: .module)
            case .notReady: String(localized: "升级盘未就绪，缺少 Ready.TXT。", bundle: .module)
            case .cancelled: String(localized: "固件更新已取消。", bundle: .module)
            case .writeFailed(let e): String(localized: "写入固件失败: \(e)", bundle: .module)
            case .sizeMismatch(let e, let a): String(localized: "文件大小不匹配: 期望 \(e)，实际 \(a)", bundle: .module)
            case .restartTimeout: String(localized: "固件已写入，但设备 90 秒内未重启。请检查设备状态。", bundle: .module)
            }
        }
    }

    public static let volumeName = "RKX3IAP"
    public static let firmwareName = "RKX3.bin"

    public enum Target: Sendable {
        case alreadyMounted
        case newUSBVolume(locationID: UInt32, excluding: Set<UInt64>)
    }

    public struct Volume: Equatable, Sendable {
        public let url: URL
        public let mediaID: UInt64
        public let usbLocationID: UInt32
    }

    private let volumes: @Sendable () -> [Volume]
    public var volumeTimeout: Duration
    public var readyTimeout: Duration
    public var restartTimeout: Duration
    public var pollInterval: Duration

    public init() {
        self.init(volumes: Self.usbVolumes)
    }

    init(volumes: @escaping @Sendable () -> [Volume], volumeTimeout: Duration = .seconds(30),
         readyTimeout: Duration = .seconds(15), restartTimeout: Duration = .seconds(90),
         pollInterval: Duration = .milliseconds(300)) {
        self.volumes = volumes
        self.volumeTimeout = volumeTimeout
        self.readyTimeout = readyTimeout
        self.restartTimeout = restartTimeout
        self.pollInterval = pollInterval
    }

    public func upgradeVolumes() -> [Volume] {
        volumes().filter { Self.isUpgradeName($0.url.lastPathComponent) }
    }

    static func isUpgradeName(_ name: String) -> Bool {
        let upper = name.uppercased()
        if upper == volumeName { return true }
        guard upper.hasPrefix(volumeName + " ") else { return false }
        let suffix = upper.dropFirst(volumeName.count + 1)
        return !suffix.isEmpty && suffix.allSatisfy { $0.isASCII && $0.isNumber }
    }

    private static func usbVolumes() -> [Volume] {
        RykenFirmware.usbVolumes { isUpgradeName($0.lastPathComponent) }
            .map { Volume(url: $0.url, mediaID: $0.mediaID, usbLocationID: $0.usbLocationID) }
    }

    /// Runs steps 2–4. Call after the tester was told to enter upgrade mode
    /// (or the user put it in USB-disk mode by hand).
    public func install(_ firmware: Data, target: Target = .alreadyMounted,
                        progress: @Sendable (Step) -> Void) async throws(Failure) {
        guard !firmware.isEmpty else { throw .emptyFirmware }

        progress(.findingVolume)
        let candidates: [Volume]?
        switch target {
        case .alreadyMounted:
            candidates = await poll(volumeTimeout) {
                let matches = upgradeVolumes()
                return matches.isEmpty ? nil : matches
            }
        case .newUSBVolume(let location, let existing):
            candidates = await poll(volumeTimeout) {
                let matches = upgradeVolumes().filter { $0.usbLocationID == location && !existing.contains($0.mediaID) }
                return matches.isEmpty ? nil : matches
            }
        }
        guard !Task.isCancelled else { throw .cancelled }
        guard let candidates, let volume = candidates.first else { throw .volumeNotFound }
        guard candidates.count == 1 else { throw .ambiguousVolume }

        progress(.waitingForReady)
        let ready = await poll(readyTimeout) {
            guard upgradeVolumes().contains(volume) else { return false }
            return FileManager.default.fileExists(atPath: volume.url.appendingPathComponent("Ready.TXT").path) ? true : nil
        }
        guard !Task.isCancelled else { throw .cancelled }
        guard ready != false else { throw .targetChanged }
        guard ready == true else { throw .notReady }

        progress(.writing)
        try write(firmware, to: volume)

        progress(.waitingForRestart)
        guard await poll(restartTimeout, { upgradeVolumes().contains(volume) ? nil : true }) != nil else { throw .restartTimeout }
        progress(.done)
    }

    private func write(_ firmware: Data, to volume: Volume) throws(Failure) {
        // Pin the selected directory so reusing the mount path cannot redirect a write.
        let directory = open(volume.url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard directory >= 0 else { throw .targetChanged }
        defer { close(directory) }
        var opened = stat(), mounted = stat(), ready = stat()
        guard upgradeVolumes().contains(volume), fstat(directory, &opened) == 0,
              lstat(volume.url.path, &mounted) == 0, opened.st_dev == mounted.st_dev, opened.st_ino == mounted.st_ino else {
            throw .targetChanged
        }
        guard fstatat(directory, "Ready.TXT", &ready, AT_SYMLINK_NOFOLLOW) == 0,
              ready.st_mode & S_IFMT == S_IFREG else { throw .notReady }
        guard !Task.isCancelled else { throw .cancelled }

        // Match the original updater: remove old images, then write RKX3.bin in
        // place. A staging file would need room for two images on the IAP disk.
        try removeImages(in: directory)
        let fd = openat(directory, Self.firmwareName, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard fd >= 0 else { throw .writeFailed(String(cString: strerror(errno))) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        do {
            try file.write(contentsOf: firmware)
            try file.synchronize()
        } catch { throw .writeFailed(error.localizedDescription) }
        var written = stat()
        guard fstat(fd, &written) == 0 else { throw .writeFailed(String(cString: strerror(errno))) }
        guard written.st_size == firmware.count else {
            throw .sizeMismatch(expected: firmware.count, actual: Int(written.st_size))
        }
    }

    /// Deletes regular files with a `.bin` extension (any case) in `directory`.
    private func removeImages(in directory: Int32) throws(Failure) {
        let listing = dup(directory)
        guard listing >= 0, let dir = fdopendir(listing) else {
            if listing >= 0 { close(listing) }
            throw .writeFailed(String(cString: strerror(errno)))
        }
        defer { closedir(dir) }
        var names: [String] = []
        while let entry = readdir(dir) {
            let name = withUnsafeBytes(of: entry.pointee.d_name) { String(decoding: $0.prefix(Int(entry.pointee.d_namlen)), as: UTF8.self) }
            guard (name as NSString).pathExtension.lowercased() == "bin" else { continue }
            var info = stat()
            guard fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) == 0, info.st_mode & S_IFMT == S_IFREG else { continue }
            names.append(name)
        }
        for name in names where unlinkat(directory, name, 0) != 0 && errno != ENOENT {
            throw .writeFailed(String(cString: strerror(errno)))
        }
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

/// Mounted volumes on USB media for which `include` returns true. `include`
/// runs only for USB volumes, so it may touch the file system without
/// blocking on network mounts.
func usbVolumes(where include: (URL) -> Bool) -> [(url: URL, mediaID: UInt64, usbLocationID: UInt32)] {
    guard let session = DASessionCreate(kCFAllocatorDefault) else { return [] }
    let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil) ?? []
    return urls.compactMap { url in
        guard let disk = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, url as CFURL) else { return nil }
        let media = DADiskCopyIOMedia(disk)
        guard media != 0 else { return nil }
        defer { IOObjectRelease(media) }
        var id: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(media, &id) == KERN_SUCCESS,
              let location = usbLocationID(of: media), include(url) else { return nil }
        return (url, id, location)
    }
}
