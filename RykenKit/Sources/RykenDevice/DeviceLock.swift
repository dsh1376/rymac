import Foundation

/// Exclusive per-device lock, `<temp>/ryken_device_lock_<usb serial>.lock`.
///
/// Same file name as the original Windows host and the Tauri port, so the
/// apps exclude each other. The lock is an `flock` on an open descriptor and
/// is released when the value is deinitialized or the process exits.
public final class DeviceLock: Sendable {
    public let path: String
    private let descriptor: Int32

    public enum Failure: Error, Equatable, CustomStringConvertible {
        /// Another process holds the lock.
        case busy
        case cannotCreate(errno: Int32)

        public var description: String {
            switch self {
            case .busy: String(localized: "设备被其他进程占用", bundle: .module)
            case .cannotCreate(let e): String(localized: "创建锁文件失败: \(String(cString: strerror(e)))", bundle: .module)
            }
        }
    }

    public static func path(forUSBSerial serial: String, directory: String = NSTemporaryDirectory()) -> String {
        (directory as NSString).appendingPathComponent("ryken_device_lock_\(serial).lock")
    }

    public convenience init(usbSerial: String) throws(Failure) {
        try self.init(path: Self.path(forUSBSerial: usbSerial))
    }

    public init(path: String) throws(Failure) {
        let fd = open(path, O_WRONLY | O_CREAT | O_CLOEXEC, 0o644)
        guard fd >= 0 else { throw .cannotCreate(errno: errno) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            let e = errno
            close(fd)
            throw e == EWOULDBLOCK ? .busy : .cannotCreate(errno: e)
        }
        self.path = path
        self.descriptor = fd
    }

    deinit {
        close(descriptor)
    }
}
