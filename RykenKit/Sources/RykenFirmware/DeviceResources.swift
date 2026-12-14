import CoreGraphics
import Foundation

/// Files on the tester's resource disk that RyMac may replace.
///
/// The tester shows its 4 MB SPI flash volume as the `RKX3` USB disk when
/// Back is held while the cable is plugged in. Only these three paths are
/// ever written. The firmware flashes `FlashIAP.bin`, `main/main.bin` and
/// `RKX3.bin` into internal flash at boot, so RyMac never creates them.
public enum DeviceResource: String, CaseIterable, Sendable, Identifiable {
    case theme = "main/color.txt"
    case bootLogo = "logo/logo.bmp"
    case protocolBackground = "main/chpro.bmp"

    public var id: String { rawValue }
    var directory: String { String(rawValue.prefix { $0 != "/" }) }
    var fileName: String { String(rawValue.drop { $0 != "/" }.dropFirst()) }

    /// Checks that `data` is a file the firmware can read at this path.
    public func validate(_ data: Data) throws(DeviceResourceError) {
        switch self {
        case .theme: _ = try DeviceTheme(data: data)
        case .bootLogo, .protocolBackground: _ = try RGB565Image(bmp: data)
        }
    }
}

public enum DeviceResourceError: Error, Equatable, CustomStringConvertible {
    case themeKeyMissing(String)
    case invalidImage
    case noVolume
    case volumeChanged
    case missingDirectory(String)
    case writeFailed(String)
    case verifyFailed
    case unmountFailed(String)

    public var description: String {
        switch self {
        case .themeKeyMissing(let key): String(localized: "color.txt 缺少 \(key) 项。", bundle: .module)
        case .invalidImage: String(localized: "图片必须是 240×240 的 16 位 RGB565 BMP。", bundle: .module)
        case .noVolume: String(localized: "未找到 RKX3 资源盘。请按住返回键再插入数据线，进入 U 盘模式。", bundle: .module)
        case .volumeChanged: String(localized: "资源盘已变化，请重新选择。", bundle: .module)
        case .missingDirectory(let d): String(localized: "资源盘上没有 \(d) 文件夹，不像 RKX3 资源盘。", bundle: .module)
        case .writeFailed(let e): String(localized: "写入资源盘失败: \(e)", bundle: .module)
        case .verifyFailed: String(localized: "写入后读回的内容不一致。", bundle: .module)
        case .unmountFailed(let e): String(localized: "推出资源盘失败: \(e)", bundle: .module)
        }
    }
}

// MARK: color.txt

/// The eight colors in `main/color.txt`: lines like `电压数值颜色VBusTX:FFFFFF`
/// in UTF-8 with CRLF. Editing replaces only the six hex digits after each
/// key, so the labels, line order, line endings and trailing note stay as
/// they were.
public struct DeviceTheme: Equatable, Sendable {
    public enum Key: String, CaseIterable, Sendable, Identifiable {
        case voltageText = "VBusTX", currentText = "IBusTX", powerText = "PBusTX"
        case voltageBackground = "VBusBG", currentBackground = "IBusBG", powerBackground = "PBusBG"
        case protocolText1 = "Pro1TX", protocolText2 = "Pro2TX"
        public var id: String { rawValue }
    }

    /// The values shipped with firmware V2.01.
    public static let factory: [Key: UInt32] = [
        .voltageText: 0xFFFFFF, .currentText: 0xFFFFFF, .powerText: 0xFFFFFF,
        .voltageBackground: 0x10B692, .currentBackground: 0x2B5CFB, .powerBackground: 0xFA1F4E,
        .protocolText1: 0xFFFFFF, .protocolText2: 0xFFFFFF,
    ]

    public private(set) var data: Data
    private let digits: [Key: Range<Int>]

    public init(data: Data) throws(DeviceResourceError) {
        let bytes = [UInt8](data)
        var digits: [Key: Range<Int>] = [:]
        for key in Key.allCases {
            let marker = Array((key.rawValue + ":").utf8)
            guard let start = Self.find(marker, in: bytes) else { throw .themeKeyMissing(key.rawValue) }
            let range = (start + marker.count)..<(start + marker.count + 6)
            guard range.upperBound <= bytes.count, bytes[range].allSatisfy(Self.isHex) else {
                throw .themeKeyMissing(key.rawValue)
            }
            digits[key] = range
        }
        self.data = data
        self.digits = digits
    }

    public subscript(key: Key) -> UInt32 {
        get { UInt32(String(decoding: data[digits[key]!], as: UTF8.self), radix: 16)! }
        set {
            guard newValue != self[key] else { return }
            data.replaceSubrange(digits[key]!, with: Array(String(format: "%06X", newValue & 0xFFFFFF).utf8))
        }
    }

    private static func isHex(_ b: UInt8) -> Bool {
        (0x30...0x39).contains(b) || (0x41...0x46).contains(b) || (0x61...0x66).contains(b)
    }

    private static func find(_ needle: [UInt8], in haystack: [UInt8]) -> Int? {
        guard haystack.count >= needle.count else { return nil }
        return (0...(haystack.count - needle.count)).first { haystack[$0..<$0 + needle.count].elementsEqual(needle) }
    }
}

// MARK: RGB565 BMP

/// A 240×240 image in the layout of the stock `logo.bmp` and `chpro.bmp`:
/// a 70-byte header (BITMAPV3INFOHEADER, BI_BITFIELDS with masks F800, 07E0,
/// 001F), then little-endian 16-bit pixels, bottom row first.
public struct RGB565Image: Equatable, Sendable {
    public static let width = 240
    public static let height = 240
    static let headerSize = 70
    public static let fileSize = headerSize + width * height * 2

    /// Pixels in RGB565, top row first.
    public var pixels: [UInt16]

    public init(pixels: [UInt16]) {
        precondition(pixels.count == Self.width * Self.height)
        self.pixels = pixels
    }

    /// Reads a 240×240, 16-bit RGB565 BMP, bottom-up or top-down.
    public init(bmp: Data) throws(DeviceResourceError) {
        let b = [UInt8](bmp)
        func u16(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
        func u32(_ i: Int) -> UInt32 { UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24 }
        guard b.count >= 66, b[0] == 0x42, b[1] == 0x4D else { throw .invalidImage }
        let offset = Int(u32(10)), headerSize = Int(u32(14))
        let height = Int32(bitPattern: u32(22))
        guard headerSize >= 52, Int(u32(18)) == Self.width, abs(Int(height)) == Self.height,
              u16(26) == 1, u16(28) == 16, u32(30) == 3,
              u32(54) == 0xF800, u32(58) == 0x07E0, u32(62) == 0x001F,
              offset >= 66, offset + Self.width * Self.height * 2 <= b.count else { throw .invalidImage }
        var pixels = [UInt16](repeating: 0, count: Self.width * Self.height)
        for row in 0..<Self.height {
            let source = offset + (height > 0 ? Self.height - 1 - row : row) * Self.width * 2
            for x in 0..<Self.width {
                pixels[row * Self.width + x] = UInt16(b[source + 2 * x]) | UInt16(b[source + 2 * x + 1]) << 8
            }
        }
        self.pixels = pixels
    }

    /// Encodes the stock layout, byte for byte.
    public func bmp() -> Data {
        var d = Data(capacity: Self.fileSize)
        func u16(_ v: Int) { d.append(UInt8(v & 0xFF)); d.append(UInt8(v >> 8 & 0xFF)) }
        func u32(_ v: Int) { u16(v & 0xFFFF); u16(v >> 16 & 0xFFFF) }
        d.append(contentsOf: [0x42, 0x4D])
        u32(Self.fileSize); u32(0); u32(Self.headerSize)
        u32(56); u32(Self.width); u32(Self.height); u16(1); u16(16); u32(3)
        u32(Self.width * Self.height * 2); u32(0); u32(0); u32(0); u32(0)
        u32(0xF800); u32(0x07E0); u32(0x001F); u32(0)
        for row in (0..<Self.height).reversed() {
            for x in 0..<Self.width { u16(Int(pixels[row * Self.width + x])) }
        }
        return d
    }

    /// Scales `image` to fill 240×240, crops the center, and reduces it to RGB565.
    public init(filling image: CGImage) {
        let w = Self.width, h = Self.height
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        let scale = max(Double(w) / Double(image.width), Double(h) / Double(image.height))
        let size = CGSize(width: Double(image.width) * scale, height: Double(image.height) * scale)
        let rect = CGRect(x: (Double(w) - size.width) / 2, y: (Double(h) - size.height) / 2, width: size.width, height: size.height)
        rgba.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: w, height: h))
            context.interpolationQuality = .high
            context.draw(image, in: rect)
        }
        self.pixels = (0..<w * h).map { i in
            Self.rgb565(r: rgba[i * 4], g: rgba[i * 4 + 1], b: rgba[i * 4 + 2])
        }
    }

    static func rgb565(r: UInt8, g: UInt8, b: UInt8) -> UInt16 {
        // Round to the nearest level instead of truncating.
        let r5 = (UInt16(r) * 31 + 127) / 255, g6 = (UInt16(g) * 63 + 127) / 255, b5 = (UInt16(b) * 31 + 127) / 255
        return r5 << 11 | g6 << 5 | b5
    }

    /// The image as the tester's screen shows it.
    public func cgImage() -> CGImage {
        var rgba = [UInt8](repeating: 255, count: pixels.count * 4)
        for (i, p) in pixels.enumerated() {
            let r = (p >> 11) & 0x1F, g = (p >> 5) & 0x3F, b = p & 0x1F
            rgba[i * 4] = UInt8((r * 255 + 15) / 31)
            rgba[i * 4 + 1] = UInt8((g * 255 + 31) / 63)
            rgba[i * 4 + 2] = UInt8((b * 255 + 15) / 31)
        }
        let provider = CGDataProvider(data: Data(rgba) as CFData)!
        return CGImage(width: Self.width, height: Self.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: Self.width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }
}

// MARK: Resource disk

/// The `RKX3` resource disk: discovery, reading, and guarded replacement of
/// the files in `DeviceResource`.
public struct ResourceDisk: Sendable {
    public struct Volume: Equatable, Sendable, Identifiable {
        public let url: URL
        public let mediaID: UInt64
        public var id: UInt64 { mediaID }
        public var name: String { url.lastPathComponent }
        /// True when the volume label is `RKX3`, as the manual names it.
        public var hasExpectedName: Bool { ResourceDisk.isResourceName(name) }
    }

    public static let volumeName = "RKX3"

    private let volumes: @Sendable () -> [Volume]

    public init() {
        self.init(volumes: Self.mountedVolumes)
    }

    init(volumes: @escaping @Sendable () -> [Volume]) {
        self.volumes = volumes
    }

    /// USB volumes that hold `main/color.txt` and a `logo` folder. The
    /// firmware disk `RKX3IAP` never qualifies.
    public func resourceVolumes() -> [Volume] { volumes() }

    static func isResourceName(_ name: String) -> Bool {
        let upper = name.uppercased()
        if upper == volumeName { return true }
        guard upper.hasPrefix(volumeName + " ") else { return false }
        let suffix = upper.dropFirst(volumeName.count + 1)
        return !suffix.isEmpty && suffix.allSatisfy { $0.isASCII && $0.isNumber }
    }

    static func looksLikeResourceDisk(_ url: URL) -> Bool {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        return !FirmwareUpdater.isUpgradeName(url.lastPathComponent)
            && fm.fileExists(atPath: url.appendingPathComponent(DeviceResource.theme.rawValue).path)
            && fm.fileExists(atPath: url.appendingPathComponent("logo").path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    private static func mountedVolumes() -> [Volume] {
        usbVolumes { looksLikeResourceDisk($0) }.map { Volume(url: $0.url, mediaID: $0.mediaID) }
    }

    /// Unmounts `volume` and the other volumes of the same tester (its
    /// `RKX3IAP` firmware disk) so that the cable can be pulled. The tester
    /// ignores an eject: it presents the media again at once and macOS mounts
    /// it again. So this unmounts and does not eject.
    public func unmount(_ volume: Volume) async throws(DeviceResourceError) {
        let all = usbVolumes { _ in true }
        guard let location = all.first(where: { $0.mediaID == volume.mediaID })?.usbLocationID else {
            throw .volumeChanged
        }
        for sibling in all where sibling.usbLocationID == location {
            do { try await FileManager.default.unmountVolume(at: sibling.url, options: []) } catch {
                throw .unmountFailed(error.localizedDescription)
            }
        }
    }

    public func read(_ resource: DeviceResource, from volume: Volume) throws(DeviceResourceError) -> Data {
        guard resourceVolumes().contains(volume) else { throw .volumeChanged }
        do { return try Data(contentsOf: volume.url.appendingPathComponent(resource.rawValue)) } catch {
            throw .writeFailed(error.localizedDescription)
        }
    }

    /// Replaces one resource file. The current file is first copied into
    /// `backupDirectory`; the new one is written to a temporary name, flushed,
    /// renamed over the old one and read back. Returns the backup, if any.
    @discardableResult
    public func write(_ data: Data, as resource: DeviceResource, to volume: Volume,
                      backupDirectory: URL) throws(DeviceResourceError) -> URL? {
        try resource.validate(data)
        let root = open(volume.url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard root >= 0 else { throw .volumeChanged }
        defer { close(root) }
        var opened = stat(), mounted = stat()
        guard resourceVolumes().contains(volume), fstat(root, &opened) == 0,
              lstat(volume.url.path, &mounted) == 0, opened.st_dev == mounted.st_dev, opened.st_ino == mounted.st_ino else {
            throw .volumeChanged
        }
        let directory = openat(root, resource.directory, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard directory >= 0 else { throw .missingDirectory(resource.directory) }
        defer { close(directory) }

        let backup = try backUp(resource, in: directory, to: backupDirectory)

        // An 8.3 name, so FAT needs no long-name entries for it.
        let temporary = "RYMAC.TMP"
        let fd = openat(directory, temporary, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard fd >= 0 else { throw .writeFailed(String(cString: strerror(errno))) }
        do {
            let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            try file.write(contentsOf: data)
            _ = fcntl(fd, F_FULLFSYNC)
            try file.close()
        } catch {
            unlinkat(directory, temporary, 0)
            throw .writeFailed(error.localizedDescription)
        }
        guard renameat(directory, temporary, directory, resource.fileName) == 0 else {
            let message = String(cString: strerror(errno))
            unlinkat(directory, temporary, 0)
            throw .writeFailed(message)
        }
        // macOS keeps extended attributes on FAT in AppleDouble files; the
        // tester does not need them.
        for name in ["._" + resource.fileName, "._" + temporary] { unlinkat(directory, name, 0) }
        _ = fcntl(directory, F_FULLFSYNC)
        guard (try? Data(contentsOf: volume.url.appendingPathComponent(resource.rawValue))) == data else { throw .verifyFailed }
        return backup
    }

    private func backUp(_ resource: DeviceResource, in directory: Int32, to backupDirectory: URL) throws(DeviceResourceError) -> URL? {
        let fd = openat(directory, resource.fileName, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else {
            if errno == ENOENT { return nil }
            throw .writeFailed(String(cString: strerror(errno)))
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            let old = try handle.readToEnd() ?? Data()
            let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current,
                                                    formatOptions: [.withFullDate, .withTime, .withColonSeparatorInTime, .withFractionalSeconds])
                .replacingOccurrences(of: ":", with: "")
            let folder = backupDirectory.appendingPathComponent(stamp).appendingPathComponent(resource.directory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let target = folder.appendingPathComponent(resource.fileName)
            try old.write(to: target, options: .withoutOverwriting)
            return target
        } catch {
            throw .writeFailed(error.localizedDescription)
        }
    }
}
