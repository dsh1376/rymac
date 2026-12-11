import Foundation
@preconcurrency import IOKit.hid
import os

/// Watches for testers being plugged in and out.
///
/// `updates` yields the full list of connected testers, sorted by USB serial,
/// once at start and again after each change. The IOHIDManager is opened
/// without seizing, so it does not interfere with open sessions.
public final class TesterMonitor: @unchecked Sendable {
    public let updates: AsyncStream<[TesterInfo]>

    private let continuation: AsyncStream<[TesterInfo]>.Continuation
    private let manager: IOHIDManager
    private let running = OSAllocatedUnfairLock(initialState: true)
    /// Keyed by the IOHIDDevice pointer; only touched on the monitor thread.
    private var testers: [UnsafeMutableRawPointer: TesterInfo] = [:]
    private nonisolated(unsafe) var runLoop: CFRunLoop?
    private nonisolated(unsafe) var thread: Thread?

    public init() {
        manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, matchingDictionary())
        (updates, continuation) = AsyncStream.makeStream(of: [TesterInfo].self, bufferingPolicy: .bufferingNewest(1))
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in run(ready: ready) }
        thread.name = "RykenTesterMonitor"
        thread.qualityOfService = .utility
        self.thread = thread
        thread.start()
        ready.wait()
    }

    private func run(ready: DispatchSemaphore) {
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            guard let context else { return }
            Unmanaged<TesterMonitor>.fromOpaque(context).takeUnretainedValue().added(device)
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            guard let context else { return }
            Unmanaged<TesterMonitor>.fromOpaque(context).takeUnretainedValue().removed(device)
        }, context)
        let current: CFRunLoop = CFRunLoopGetCurrent()!
        IOHIDManagerScheduleWithRunLoop(manager, current, CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        runLoop = current
        ready.signal()
        // Matching callbacks for devices already present fire on the first
        // run loop pass; drain them so the first update is complete.
        CFRunLoopRunInMode(.defaultMode, 0, false)
        publish()
        while running.withLock({ $0 }) {
            CFRunLoopRunInMode(.defaultMode, 0.25, false)
        }
        IOHIDManagerUnscheduleFromRunLoop(manager, current, CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    private func added(_ device: IOHIDDevice) {
        testers[Unmanaged.passUnretained(device).toOpaque()] = testerInfo(of: device)
        publish()
    }

    private func removed(_ device: IOHIDDevice) {
        testers[Unmanaged.passUnretained(device).toOpaque()] = nil
        publish()
    }

    private func publish() {
        continuation.yield(testers.values.sorted { $0.usbSerial < $1.usbSerial })
    }

    /// Stops watching and ends `updates`. Safe to call twice.
    public func stop() {
        let wasRunning = running.withLock { r in defer { r = false }; return r }
        guard wasRunning else { return }
        if let runLoop { CFRunLoopWakeUp(runLoop) }
        while thread?.isFinished == false { usleep(1_000) }
        continuation.finish()
    }

    deinit { stop() }
}
