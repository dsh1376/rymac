// Command-line probe for the IOKit transport: handshake, ready, then the
// 0x20 frame rate for each sampling interval. Always sends AA 05 01 on exit.

import Foundation
import os
import RykenDevice
import RykenProtocol

struct Counters {
    var handshake: [UInt8]?
    var measurements = 0
    var firstMeasurement: [UInt8]?
    var accepts = 0
    var other: [UInt8: Int] = [:]
}

func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02X", $0) }.joined(separator: " ") }

func sleep(seconds: Double) { usleep(useconds_t(seconds * 1_000_000)) }

func run() async throws -> Int32 {
    let testers = connectedTesters()
    print("testers:", testers.map { "\($0.product) usb=\($0.usbSerial)" })
    guard let tester = testers.first(where: { CommandLine.arguments.count < 2 || $0.usbSerial == CommandLine.arguments[1] }) else {
        print("no tester found")
        return 1
    }
    let lock = try DeviceLock(usbSerial: tester.usbSerial)
    print("lock:", lock.path)
    let connection = try HIDConnection.open(usbSerial: tester.usbSerial)
    defer {
        try? connection.send(Packets.disconnect)
        sleep(seconds: 0.05)
        connection.close()
        print("sent AA 05 01 and closed")
    }

    let counters = OSAllocatedUnfairLock(initialState: Counters())
    let reader = Task.detached {
        for await report in connection.reports {
            let r = report.bytes
            counters.withLock { c in
                switch r.count > 2 ? r[2] : 0xFF {
                case Command.handshake.rawValue where c.handshake == nil: c.handshake = r
                case FrameCommand.measurement:
                    c.measurements += 1
                    if c.firstMeasurement == nil { c.firstMeasurement = r }
                case Command.sampling.rawValue where isAccept(r, for: .sampling): c.accepts += 1
                default: c.other[r.count > 2 ? r[2] : 0xFF, default: 0] += 1
                }
            }
        }
    }
    defer { reader.cancel() }

    let date = HandshakeDate(date: Date())
    try connection.send(Handshake.request(date))
    var response: [UInt8]?
    for _ in 0..<100 where response == nil {
        sleep(seconds: 0.01)
        response = counters.withLock { $0.handshake }
    }
    guard let response else {
        print("no handshake response within 1 s")
        return 2
    }
    print("handshake response:", hex(Array(response.prefix(26))))
    switch try Handshake.parseResponse(response, sentDate: date) {
    case .inUse(let id):
        print("device in use by another host:", id)
        return 3
    case .online(let id, let ready):
        print("online:", id)
        try connection.send(ready)
    }

    sleep(seconds: 0.5)
    let afterReady = counters.withLock { c in defer { c.measurements = 0 }; return c.measurements }
    print("0x20 frames in 0.5 s after ready, before AA 02:", afterReady)

    for interval: UInt16 in [10, 20, 100, 200, 1000] {
        try connection.send(Packets.sampling(enabled: true, intervalMs: interval))
        sleep(seconds: 0.3)
        counters.withLock { $0.measurements = 0 }
        let start = Date()
        for _ in 0..<3 { try connection.send(Packets.heartbeat); sleep(seconds: 1) }
        let elapsed = Date().timeIntervalSince(start)
        let n = counters.withLock { $0.measurements }
        print(String(format: "interval %4d ms: %4d frames in %.2f s = %6.1f /s", interval, n, elapsed, Double(n) / elapsed))
    }
    try connection.send(Packets.sampling(enabled: false, intervalMs: 200))
    sleep(seconds: 0.3)
    let c = counters.withLock { $0 }
    if let f = c.firstMeasurement, let m = Reading(report: f) {
        print("first 0x20:", hex(Array(f.prefix(25))))
        print("decoded:", m, "power:", m.power)
    }
    print("sampling accepts:", c.accepts, "other commands:", c.other)
    return 0
}

/// `rkprobe session`: the same device through `TesterMonitor` and
/// `DeviceSession`, for 3 s with sampling on, then `close()`. Prints the
/// identity and the link counters.
func runSession() async throws -> Int32 {
    let monitor = TesterMonitor()
    var iterator = monitor.updates.makeAsyncIterator()
    let testers = await iterator.next() ?? []
    monitor.stop()
    print("monitor:", testers.map { "\($0.product) usb=\($0.usbSerial)" })
    guard let tester = testers.first else { print("no tester found"); return 1 }
    let session = try DeviceSession.open(tester)
    let id = try await session.connect()
    print("online:", id.serial, id.hardwareVersion, id.firmwareVersion, "mcu:", id.mcuID)
    try await session.setSampling(enabled: true, intervalMs: 100)
    let counter = Task {
        var readings = 0, accepts = 0, last: Reading?, end: SessionEnd?
        for await e in session.events {
            switch e {
            case .reading(let r, _): readings += 1; last = r
            case .accepted: accepts += 1
            case .ended(let x): end = x
            default: break
            }
        }
        return (readings, accepts, last, end)
    }
    try await Task.sleep(for: .seconds(3))
    try await session.setSampling(enabled: false)
    print("link:", await session.diagnostics)
    await session.close()
    let (readings, accepts, last, end) = await counter.value
    print("readings:", readings, "accepts:", accepts, "end:", end.map { "\($0)" } ?? "nil")
    if let last { print("last:", last) }
    return 0
}

do {
    exit(try await CommandLine.arguments.dropFirst().first == "session" ? runSession() : run())
} catch {
    print("error:", error)
    exit(10)
}
