import Foundation
import os
import Testing
@testable import RykenFirmware

/// A fake `/Volumes` in a temporary directory.
struct FakeVolumes {
    let root: URL
    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("rkfw-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    var volume: URL { root.appendingPathComponent("RKX3IAP") }
    func mount(ready: Bool = true, files: [String] = []) throws {
        try FileManager.default.createDirectory(at: volume, withIntermediateDirectories: true)
        if ready { try Data("ok".utf8).write(to: volume.appendingPathComponent("Ready.TXT")) }
        for f in files { try Data([1]).write(to: volume.appendingPathComponent(f)) }
    }
    func unmount() { try? FileManager.default.removeItem(at: volume) }
    func cleanup() { try? FileManager.default.removeItem(at: root) }
}

func updater(_ v: FakeVolumes) -> FirmwareUpdater {
    FirmwareUpdater(volumes: {
        let fm = FileManager.default
        let urls = (try? fm.contentsOfDirectory(at: v.root, includingPropertiesForKeys: nil)) ?? []
        return urls.compactMap { url in
            guard let id = (try? fm.attributesOfItem(atPath: url.path)[.systemFileNumber]) as? NSNumber else { return nil }
            let port: UInt32 = url.lastPathComponent.hasSuffix(" 1") ? 2 : 1
            return FirmwareUpdater.Volume(url: url, mediaID: id.uint64Value, usbLocationID: port)
        }
    }, volumeTimeout: .milliseconds(200), readyTimeout: .milliseconds(100),
                    restartTimeout: .milliseconds(500), pollInterval: .milliseconds(10))
}

@Suite struct FirmwareUpdaterTests {
    @Test func writesFirmwareAndWaitsForRestart() async throws {
        let v = try FakeVolumes(); defer { v.cleanup() }
        try v.mount(files: ["OLD.BIN", "keep.txt"])
        let firmware = Data((0..<1000).map { UInt8($0 % 256) })
        let steps = OSAllocatedUnfairLock(initialState: [FirmwareUpdater.Step]())
        // The tester unmounts once it has read RKX3.bin.
        let watcher = Task {
            while !FileManager.default.fileExists(atPath: v.volume.appendingPathComponent("RKX3.bin").path) {
                try await Task.sleep(for: .milliseconds(5))
            }
            let written = try Data(contentsOf: v.volume.appendingPathComponent("RKX3.bin"))
            let others = try FileManager.default.contentsOfDirectory(atPath: v.volume.path).sorted()
            v.unmount()
            return (written, others)
        }
        try await updater(v).install(firmware) { s in steps.withLock { $0.append(s) } }
        let (written, others) = try await watcher.value
        #expect(written == firmware)
        // Old images go first, as the original updater does; no staging file is left behind.
        #expect(others == ["RKX3.bin", "Ready.TXT", "keep.txt"])
        #expect(steps.withLock { $0 } == [.findingVolume, .waitingForReady, .writing, .waitingForRestart, .done])
    }

    @Test func missingVolumeFails() async throws {
        let v = try FakeVolumes(); defer { v.cleanup() }
        await #expect(throws: FirmwareUpdater.Failure.volumeNotFound) {
            try await updater(v).install(Data([1])) { _ in }
        }
    }

    @Test func replacesAnExistingFirmwareImage() async throws {
        let v = try FakeVolumes(); defer { v.cleanup() }
        try v.mount(files: ["RKX3.bin", "rkx3_old.Bin"])
        await #expect(throws: FirmwareUpdater.Failure.restartTimeout) {
            try await updater(v).install(Data([7, 8])) { _ in }
        }
        #expect(try Data(contentsOf: v.volume.appendingPathComponent("RKX3.bin")) == Data([7, 8]))
        #expect(try FileManager.default.contentsOfDirectory(atPath: v.volume.path).sorted() == ["RKX3.bin", "Ready.TXT"])
    }

    @Test func manualUpdateWaitsForAVolumeThatMountsLate() async throws {
        let v = try FakeVolumes(); defer { v.cleanup() }
        let mounter = Task {
            try await Task.sleep(for: .milliseconds(50))
            try v.mount()
        }
        await #expect(throws: FirmwareUpdater.Failure.restartTimeout) {
            try await updater(v).install(Data([4])) { _ in }
        }
        try await mounter.value
        #expect(try Data(contentsOf: v.volume.appendingPathComponent("RKX3.bin")) == Data([4]))
    }

    @Test func ambiguousVolumesAreNeverModified() async throws {
        let v = try FakeVolumes(); defer { v.cleanup() }
        try v.mount(files: ["OLD.BIN"])
        let second = v.root.appendingPathComponent("RKX3IAP 1")
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        try Data([2]).write(to: second.appendingPathComponent("Ready.TXT"))
        await #expect(throws: FirmwareUpdater.Failure.ambiguousVolume) {
            try await updater(v).install(Data([1, 2, 3])) { _ in }
        }
        #expect(FileManager.default.fileExists(atPath: v.volume.appendingPathComponent("OLD.BIN").path))
        #expect(!FileManager.default.fileExists(atPath: v.volume.appendingPathComponent("RKX3.bin").path))
        #expect(!FileManager.default.fileExists(atPath: second.appendingPathComponent("RKX3.bin").path))
    }

    @Test func missingReadyMarkerNeverModifiesVolume() async throws {
        let v = try FakeVolumes(); defer { v.cleanup() }
        try v.mount(ready: false, files: ["OLD.BIN"])
        await #expect(throws: FirmwareUpdater.Failure.notReady) {
            try await updater(v).install(Data([1, 2, 3])) { _ in }
        }
        #expect(FileManager.default.fileExists(atPath: v.volume.appendingPathComponent("OLD.BIN").path))
        #expect(!FileManager.default.fileExists(atPath: v.volume.appendingPathComponent("RKX3.bin").path))
    }

    @Test func noRestartTimesOut() async throws {
        let v = try FakeVolumes(); defer { v.cleanup() }
        try v.mount()
        await #expect(throws: FirmwareUpdater.Failure.restartTimeout) {
            try await updater(v).install(Data([1, 2, 3])) { _ in }
        }
        #expect(FileManager.default.fileExists(atPath: v.volume.appendingPathComponent("RKX3.bin").path))
    }

    @Test func emptyFirmwareIsRejectedBeforeTouchingTheVolume() async throws {
        let v = try FakeVolumes(); defer { v.cleanup() }
        try v.mount(files: ["OLD.bin"])
        await #expect(throws: FirmwareUpdater.Failure.emptyFirmware) {
            try await updater(v).install(Data()) { _ in }
        }
        #expect(FileManager.default.fileExists(atPath: v.volume.appendingPathComponent("OLD.bin").path))
    }

    @Test func volumeNameAllowsOnlyExactNamesAndMountSuffixes() throws {
        let v = try FakeVolumes(); defer { v.cleanup() }
        try FileManager.default.createDirectory(at: v.root.appendingPathComponent("rkx3iap 1"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: v.root.appendingPathComponent("Backup RKX3IAP"), withIntermediateDirectories: true)
        #expect(updater(v).upgradeVolumes().map { $0.url.lastPathComponent } == ["rkx3iap 1"])
    }

    @Test func automaticUpdateOnlyWritesToTheNewVolumeOnTheSelectedPort() async throws {
        let v = try FakeVolumes(); defer { v.cleanup() }
        try v.mount(files: ["OLD.BIN"])
        let installer = updater(v)
        let existing = Set(installer.upgradeVolumes().map(\.mediaID))
        let newVolume = v.root.appendingPathComponent("RKX3IAP 1")
        try FileManager.default.createDirectory(at: newVolume, withIntermediateDirectories: true)
        try Data().write(to: newVolume.appendingPathComponent("Ready.TXT"))
        await #expect(throws: FirmwareUpdater.Failure.restartTimeout) {
            try await installer.install(Data([2]), target: .newUSBVolume(locationID: 2, excluding: existing)) { _ in }
        }
        #expect(try Data(contentsOf: newVolume.appendingPathComponent("RKX3.bin")) == Data([2]))
        #expect(!FileManager.default.fileExists(atPath: v.volume.appendingPathComponent("RKX3.bin").path))
    }

    @Test func volumeReplacedAtTheSamePathIsNeverWritten() async throws {
        let v = try FakeVolumes(); defer { v.cleanup() }
        try v.mount()
        let displaced = v.root.appendingPathComponent("ejected")
        await #expect(throws: FirmwareUpdater.Failure.targetChanged) {
            try await updater(v).install(Data([3])) { step in
                if step == .writing {
                    try? FileManager.default.moveItem(at: v.volume, to: displaced)
                    try? v.mount()
                }
            }
        }
        #expect(!FileManager.default.fileExists(atPath: displaced.appendingPathComponent("RKX3.bin").path))
        #expect(!FileManager.default.fileExists(atPath: v.volume.appendingPathComponent("RKX3.bin").path))
    }
}
