import Foundation
import Testing
@testable import RykenDevice

@Suite struct DeviceLockTests {
    @Test func lockIsExclusiveUntilReleased() throws {
        let path = NSTemporaryDirectory() + "ryken_lock_test_\(getpid())_\(UInt32.random(in: 0...UInt32.max)).lock"
        defer { unlink(path) }
        var first: DeviceLock? = try DeviceLock(path: path)
        // flock belongs to the open file description, so a second open in the
        // same process conflicts as another process would.
        #expect(throws: DeviceLock.Failure.busy) { try DeviceLock(path: path) }
        _ = first
        first = nil
        _ = try DeviceLock(path: path)
    }

    @Test func fileNameMatchesOriginalHost() {
        #expect(DeviceLock.path(forUSBSerial: "0895AF596A20", directory: "/t") == "/t/ryken_device_lock_0895AF596A20.lock")
    }
}
