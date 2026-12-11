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
    FirmwareUpdater(volumesDirectory: v.root, volumeTimeout: .milliseconds(200), readyTimeout: .milliseconds(100),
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
        #expect(others == ["RKX3.bin", "Ready.TXT", "keep.txt"])
        #expect(steps.withLock { $0 } == [.findingVolume, .waitingForReady, .cleaning, .writing, .waitingForRestart, .done])
    }

    @Test func missingVolumeFails() async throws {
        let v = try FakeVolumes(); defer { v.cleanup() }
        await #expect(throws: FirmwareUpdater.Failure.volumeNotFound) {
            try await updater(v).install(Data([1])) { _ in }
        }
    }

    @Test func noRestartTimesOut() async throws {
        let v = try FakeVolumes(); defer { v.cleanup() }
        try v.mount(ready: false)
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

    @Test func volumeNameMatchIsCaseInsensitiveAndPartial() throws {
        let v = try FakeVolumes(); defer { v.cleanup() }
        try FileManager.default.createDirectory(at: v.root.appendingPathComponent("rkx3iap 1"), withIntermediateDirectories: true)
        #expect(updater(v).iapVolume()?.lastPathComponent == "rkx3iap 1")
    }
}
