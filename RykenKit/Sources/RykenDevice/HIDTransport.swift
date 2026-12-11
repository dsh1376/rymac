import Foundation
@preconcurrency import IOKit.hid
import os
import RykenProtocol

public let testerVendorID = 0x2E3C
public let testerProductID = 0xAF03

/// One RK-X3 interface as IOKit enumerates it.
public struct TesterInfo: Sendable, Hashable, Identifiable {
    public var id: String { usbSerial }
    /// USB serial number, for example `0895AF596A20`. Keys the device lock.
    public let usbSerial: String
    public let product: String
    public let registryID: UInt64
    public let usbLocationID: UInt32?
}

public enum TransportError: Error, Equatable, CustomStringConvertible {
    case notFound(String)
    case openFailed(IOReturn)
    case writeFailed(IOReturn)
    case closed

    public var description: String {
        switch self {
        case .notFound(let s): String(localized: "未找到 USB 设备 \(s)", bundle: .module)
        case .openFailed(let r): String(localized: "无法打开设备 (IOReturn \(String(format: "0x%08X", r)))", bundle: .module)
        case .writeFailed(let r): String(localized: "发送数据失败 (IOReturn \(String(format: "0x%08X", r)))", bundle: .module)
        case .closed: String(localized: "设备未连接", bundle: .module)
        }
    }
}

func matchingDictionary() -> CFDictionary {
    [kIOHIDVendorIDKey: testerVendorID, kIOHIDProductIDKey: testerProductID] as CFDictionary
}

func testerInfo(of device: IOHIDDevice) -> TesterInfo {
    let serial = IOHIDDeviceGetProperty(device, kIOHIDSerialNumberKey as CFString) as? String ?? ""
    let product = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? ""
    var entryID: UInt64 = 0
    let service = IOHIDDeviceGetService(device)
    IORegistryEntryGetRegistryEntryID(service, &entryID)
    return TesterInfo(usbSerial: serial, product: product, registryID: entryID, usbLocationID: usbLocationID(of: service))
}

/// USB port identity shared by the HID and USB-storage modes of a tester.
package func usbLocationID(of service: io_registry_entry_t) -> UInt32? {
    guard service != 0 else { return nil }
    var entry = service
    IOObjectRetain(entry)
    defer { IOObjectRelease(entry) }
    while IOObjectConformsTo(entry, "IOUSBHostDevice") == 0 {
        var parent: io_registry_entry_t = 0
        guard IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent) == KERN_SUCCESS else { return nil }
        IOObjectRelease(entry)
        entry = parent
    }
    let location = IORegistryEntryCreateCFProperty(entry, "locationID" as CFString, kCFAllocatorDefault, 0)?
        .takeRetainedValue() as? NSNumber
    guard let value = location?.uint32Value, value != 0 else { return nil }
    return value
}

/// Lists the testers that are plugged in now.
public func connectedTesters() -> [TesterInfo] {
    copyDevices().map(testerInfo(of:)).sorted { $0.usbSerial < $1.usbSerial }
}

private func copyDevices() -> [IOHIDDevice] {
    let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    IOHIDManagerSetDeviceMatching(manager, matchingDictionary())
    guard let set = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else { return [] }
    return Array(set)
}

/// One input report with its arrival time.
public struct HIDReport: Sendable {
    public let bytes: [UInt8]
    /// `CLOCK_UPTIME_RAW` nanoseconds when the report reached the run loop.
    public let uptimeNanoseconds: UInt64
}

/// Current `CLOCK_UPTIME_RAW` time, the clock of `HIDReport.uptimeNanoseconds`.
public func uptimeNanoseconds() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }

/// An open HID connection to one tester.
///
/// Input reports arrive on a private thread's run loop and are delivered in
/// order through `reports`. The device is opened with `kIOHIDOptionsTypeSeizeDevice`,
/// which is what hidapi (and so the Tauri port) does on macOS.
public final class HIDConnection: @unchecked Sendable {
    public let info: TesterInfo
    /// Input reports, 64 bytes each, in arrival order. Ends when the
    /// connection closes or the device is removed.
    public let reports: AsyncStream<HIDReport>

    private let device: IOHIDDevice
    private let continuation: AsyncStream<HIDReport>.Continuation
    private let buffer: UnsafeMutablePointer<UInt8>
    private let isOpen = OSAllocatedUnfairLock(initialState: true)
    /// Written once by the run loop thread before `startRunLoopThread` returns.
    private nonisolated(unsafe) var runLoop: CFRunLoop?
    private nonisolated(unsafe) var thread: Thread?

    public static func open(usbSerial: String) throws(TransportError) -> HIDConnection {
        guard let device = copyDevices().first(where: { testerInfo(of: $0).usbSerial == usbSerial }) else {
            throw .notFound(usbSerial)
        }
        let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
        guard result == kIOReturnSuccess else { throw .openFailed(result) }
        return HIDConnection(device: device)
    }

    private init(device: IOHIDDevice) {
        self.device = device
        self.info = testerInfo(of: device)
        self.buffer = .allocate(capacity: 256)
        (reports, continuation) = AsyncStream.makeStream(of: HIDReport.self, bufferingPolicy: .bufferingNewest(4096))
        startRunLoopThread()
    }

    private func startRunLoopThread() {
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in runInputLoop(ready: ready) }
        thread.name = "RykenHID \(info.usbSerial)"
        thread.qualityOfService = .userInitiated
        self.thread = thread
        thread.start()
        ready.wait()
    }

    private func runInputLoop(ready: DispatchSemaphore) {
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(device, buffer, 256, { context, _, _, _, _, report, length in
            guard let context else { return }
            let connection = Unmanaged<HIDConnection>.fromOpaque(context).takeUnretainedValue()
            connection.continuation.yield(HIDReport(bytes: Array(UnsafeBufferPointer(start: report, count: length)),
                                                     uptimeNanoseconds: uptimeNanoseconds()))
        }, context)
        IOHIDDeviceRegisterRemovalCallback(device, { context, _, _ in
            guard let context else { return }
            Unmanaged<HIDConnection>.fromOpaque(context).takeUnretainedValue().continuation.finish()
        }, context)
        let current: CFRunLoop = CFRunLoopGetCurrent()!
        IOHIDDeviceScheduleWithRunLoop(device, current, CFRunLoopMode.defaultMode.rawValue)
        runLoop = current
        ready.signal()
        while isOpen.withLock({ $0 }) {
            CFRunLoopRunInMode(.defaultMode, 0.25, false)
        }
        IOHIDDeviceUnscheduleFromRunLoop(device, current, CFRunLoopMode.defaultMode.rawValue)
    }

    /// Sends one packet, zero padded to a 64 byte output report.
    ///
    /// The report ID argument is the first byte, as hidapi passes it; the
    /// tester has no numbered reports, so IOKit sends the 64 bytes unchanged.
    public func send(_ packet: [UInt8]) throws(TransportError) {
        guard isOpen.withLock({ $0 }) else { throw .closed }
        let bytes = report(from: packet)
        let result = bytes.withUnsafeBufferPointer {
            IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(bytes[0]), $0.baseAddress!, $0.count)
        }
        guard result == kIOReturnSuccess else { throw .writeFailed(result) }
    }

    /// Stops input delivery and closes the device. Safe to call twice.
    public func close() {
        let wasOpen = isOpen.withLock { open in defer { open = false }; return open }
        guard wasOpen else { return }
        if let runLoop { CFRunLoopWakeUp(runLoop) }
        while thread?.isFinished == false { usleep(1_000) }
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        continuation.finish()
    }

    deinit {
        close()
        buffer.deallocate()
    }
}
