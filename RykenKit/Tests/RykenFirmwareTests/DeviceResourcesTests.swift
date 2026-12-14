import CoreGraphics
import Foundation
import Testing
@testable import RykenFirmware

/// `main/color.txt` as firmware V2.01 ships it: UTF-8, CRLF, a trailing note.
private let stockTheme = Data(("电压数值颜色VBusTX:FFFFFF\r\n电流数值颜色IBusTX:FFFFFF\r\n功率数值颜色PBusTX:FFFFFF\r\n"
    + "电压背景颜色VBusBG:10b692\r\n电流背景颜色IBusBG:2b5cfb\r\n功率背景颜色PBusBG:fa1f4e\r\n"
    + "协议文本颜色Pro1TX:FFFFFF\r\n协议文本颜色Pro2TX:FFFFFF\r\n更换对应颜色时只更换冒号后面的数值，前面的字母和冒号不能更改删除\r\n").utf8)

/// The first 70 bytes of the stock `logo/logo.bmp` and `main/chpro.bmp`.
private let stockHeader: [UInt8] = [
    0x42, 0x4D, 0x46, 0xC2, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46, 0x00, 0x00, 0x00, 0x38, 0x00,
    0x00, 0x00, 0xF0, 0x00, 0x00, 0x00, 0xF0, 0x00, 0x00, 0x00, 0x01, 0x00, 0x10, 0x00, 0x03, 0x00,
    0x00, 0x00, 0x00, 0xC2, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xF8, 0x00, 0x00, 0xE0, 0x07, 0x00, 0x00, 0x1F, 0x00,
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
]

private func gradient() -> RGB565Image {
    RGB565Image(pixels: (0..<240 * 240).map { UInt16(truncatingIfNeeded: $0 &* 2654435761 >> 7) })
}

/// A fake `/Volumes/RKX3` with the stock folders.
private struct FakeDisk {
    let root: URL
    let backups: URL
    var volume: URL { root.appendingPathComponent("RKX3") }

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("rkres-\(UUID().uuidString)")
        backups = root.appendingPathComponent("backups")
        let fm = FileManager.default
        try fm.createDirectory(at: volume.appendingPathComponent("main"), withIntermediateDirectories: true)
        try fm.createDirectory(at: volume.appendingPathComponent("logo"), withIntermediateDirectories: true)
        try stockTheme.write(to: volume.appendingPathComponent("main/color.txt"))
        try gradient().bmp().write(to: volume.appendingPathComponent("logo/logo.bmp"))
    }

    var disk: ResourceDisk {
        let volume = self.volume
        return ResourceDisk(volumes: {
            guard ResourceDisk.looksLikeResourceDisk(volume),
                  let id = (try? FileManager.default.attributesOfItem(atPath: volume.path)[.systemFileNumber]) as? NSNumber
            else { return [] }
            return [ResourceDisk.Volume(url: volume, mediaID: id.uint64Value)]
        })
    }

    func cleanup() { try? FileManager.default.removeItem(at: root) }
}

@Suite struct DeviceResourcesTests {
    @Test func themeEditsOnlyTheHexDigits() throws {
        var theme = try DeviceTheme(data: stockTheme)
        #expect(theme.data == stockTheme)
        for key in DeviceTheme.Key.allCases { #expect(theme[key] == DeviceTheme.factory[key]) }
        theme[.voltageBackground] = 0x10B692 // unchanged value keeps the lower-case original
        #expect(theme.data == stockTheme)
        theme[.powerBackground] = 0x123ABC
        let expected = String(decoding: stockTheme, as: UTF8.self).replacingOccurrences(of: "PBusBG:fa1f4e", with: "PBusBG:123ABC")
        #expect(theme.data == Data(expected.utf8))
        #expect(try DeviceTheme(data: theme.data)[.powerBackground] == 0x123ABC)
    }

    @Test func themeRequiresEveryKey() {
        let broken = Data(String(decoding: stockTheme, as: UTF8.self).replacingOccurrences(of: "Pro2TX:FFFFFF", with: "Pro2TX:FFFFF").utf8)
        #expect(throws: DeviceResourceError.themeKeyMissing("Pro2TX")) { try DeviceTheme(data: broken) }
    }

    @Test func bmpMatchesTheStockLayoutAndRoundTrips() throws {
        let image = gradient()
        let bmp = image.bmp()
        #expect(bmp.count == 115_270)
        #expect(Array(bmp.prefix(70)) == stockHeader)
        // Bottom row first, little endian.
        let last = image.pixels[239 * 240]
        #expect(bmp[70] == UInt8(last & 0xFF) && bmp[71] == UInt8(last >> 8))
        #expect(try RGB565Image(bmp: bmp) == image)
        #expect(try RGB565Image(bmp: bmp).bmp() == bmp)
    }

    @Test func rejectsOtherImageFormats() {
        var wrongSize = gradient().bmp()
        wrongSize[18] = 0x40
        #expect(throws: DeviceResourceError.invalidImage) { try RGB565Image(bmp: wrongSize) }
        #expect(throws: DeviceResourceError.invalidImage) { try RGB565Image(bmp: Data([0x42, 0x4D])) }
    }

    @Test func convertsAndCropsAnyImage() throws {
        // 480×240: red left half, blue right half; the center crop keeps both.
        let w = 480, h = 240
        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h { for x in 0..<w {
            let i = (y * w + x) * 4
            rgba[i] = x < w / 2 ? 255 : 0; rgba[i + 1] = 0; rgba[i + 2] = x < w / 2 ? 0 : 255
        } }
        let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                            provider: CGDataProvider(data: Data(rgba) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        let converted = RGB565Image(filling: image)
        #expect(converted.pixels[120 * 240 + 10] == 0xF800)
        #expect(converted.pixels[120 * 240 + 230] == 0x001F)
    }

    @Test func writesWithBackupAndReadBack() throws {
        let fake = try FakeDisk(); defer { fake.cleanup() }
        let disk = fake.disk
        let volume = try #require(disk.resourceVolumes().first)
        #expect(volume.hasExpectedName)
        var theme = try DeviceTheme(data: disk.read(.theme, from: volume))
        theme[.voltageText] = 0x00FF00
        let backup = try #require(try disk.write(theme.data, as: .theme, to: volume, backupDirectory: fake.backups))
        #expect(try Data(contentsOf: backup) == stockTheme)
        #expect(try disk.read(.theme, from: volume) == theme.data)
        let names = try FileManager.default.contentsOfDirectory(atPath: fake.volume.appendingPathComponent("main").path)
        #expect(names == ["color.txt"])
    }

    @Test func refusesInvalidDataAndMissingFolders() throws {
        let fake = try FakeDisk(); defer { fake.cleanup() }
        let disk = fake.disk
        let volume = try #require(disk.resourceVolumes().first)
        #expect(throws: DeviceResourceError.invalidImage) {
            try disk.write(Data("not an image".utf8), as: .bootLogo, to: volume, backupDirectory: fake.backups)
        }
        #expect(try disk.read(.bootLogo, from: volume) == gradient().bmp())
        try FileManager.default.removeItem(at: fake.volume.appendingPathComponent("logo"))
        // Without a logo folder the volume no longer qualifies as a resource disk.
        #expect(throws: DeviceResourceError.volumeChanged) {
            try disk.write(gradient().bmp(), as: .bootLogo, to: volume, backupDirectory: fake.backups)
        }
    }

    @Test func neverTreatsTheFirmwareDiskAsAResourceDisk() {
        #expect(ResourceDisk.isResourceName("RKX3"))
        #expect(ResourceDisk.isResourceName("rkx3 1"))
        #expect(!ResourceDisk.isResourceName("RKX3IAP"))
        #expect(Set(DeviceResource.allCases.map(\.rawValue)) == ["main/color.txt", "logo/logo.bmp", "main/chpro.bmp"])
    }
}
