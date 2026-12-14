import Foundation
import os
import Testing
import RykenProtocol
@testable import RykenDevice

private func reply(_ command: UInt8, _ payload: [UInt8]) -> [UInt8] {
    report(from: buildPacket(header: deviceHeader, command: command, payload: payload))
}

private func profile(_ slot: UInt8, name: String = "Cable") -> [UInt8] {
    var r = report(from: [0xa5, 0xa5, 1, slot] + name.utf8)
    r[24] = 0x12
    r[39] = slot
    return r
}

private func connected(_ respond: @escaping @Sendable ([UInt8], FakeTransport) -> Void) async throws -> DeviceSession {
    let t = FakeTransport()
    t.onSend = { p, t in
        if p[2] == 0 { t.feed(handshakeResponse(status: 0)) }
        else { respond(p, t) }
    }
    let s = DeviceSession(transport: t, lock: nil)
    try await s.connect(date: handshakeDate)
    return s
}

@Suite struct DeviceToolsTests {
    @Test func countsCorruptionAndSequenceGapsAcrossReportKinds() async throws {
        let t = answeringTransport()
        let s = DeviceSession(transport: t, lock: nil)
        try await s.connect(date: handshakeDate)
        for n: UInt8 in [9, 0, 3, 4] {
            var frame = n == 0 ? reply(0x30, [2, 3]) : reply(0x20, Array(repeating: 0, count: 22))
            frame[63] = n
            if n == 3 { frame[3] ^= 1 }
            t.feed(frame)
        }
        try await s.setSampling(enabled: true)
        let d = await s.diagnostics
        await s.close()
        #expect(d.measurements == 3)
        #expect(d.protocolReports == 1)
        #expect(d.crcErrors == 1)
        #expect(d.sequenceBreaks == 1)
        #expect(d.missingLowerBound == 2)
    }

    @Test func readsDirectoryAndDownloadsExactlyTheDeclaredPoints() async throws {
        let name = Array("07-10MS.".utf8)
        let s = try await connected { p, t in
            switch p[2] {
            case 9:
                #expect(p == buildPacket(header: hostHeader, command: 9, payload: [1]))
                t.feed(reply(9, [1] + name + [0, 15]))
            case 10:
                #expect(p[3..<9].elementsEqual(name.prefix(6)))
                t.feed(reply(10, [0] + Array(0..<56)))
            case 11: t.feed(reply(10, [1, 56, 57, 58, 59]))
            default: break
            }
        }
        let entries = try await s.offlineRecords()
        let record = try #require(entries.first)
        #expect(record.name == "07-10MS.bin")
        #expect(record.points == 15)
        let bytes = try await s.download(record)
        await s.close()
        #expect(bytes == Data(0..<60))
    }

    @Test func flagsAmbiguousAndForeignNamesAndRefusesDamagedDirectory() async throws {
        // Valid tester names never share six bytes; a file copied onto the
        // RKX3 disk can.
        let a = Array("04-100MS".utf8) + [0, 1]
        let b = Array("04-100XY".utf8) + [0, 1]
        let c = Array("02-1SEC.".utf8) + [0, 0]
        let s = try await connected { p, t in
            if p[2] == 9 { t.feed(reply(9, [3] + a + b + c)) }
        }
        let entries = try await s.offlineRecords()
        #expect(entries.map(\.issue) == [.ambiguous, .unknownName, .empty])
        #expect(entries.map(\.name) == ["04-100MS.bin", "04-100XY", "02-1SEC.bin"])
        await #expect(throws: DeviceToolError.ambiguous) { try await s.download(entries[0]) }
        await s.close()
        let damaged = try await connected { p, t in
            if p[2] == 9 {
                var r = reply(9, [1] + a)
                r[5] ^= 1
                t.feed(r)
            }
        }
        await #expect(throws: DeviceToolError.invalidResponse) { try await damaged.offlineRecords() }
        await damaged.close()
    }

    @Test func refusesADirectoryOverFiveEntries() async throws {
        // Six entries need 66 bytes; the report holds 64.
        let overflow = report(from: [0x55, 66, 9, 6, 0, 0x30])
        let s = try await connected { p, t in
            if p[2] == 9 { t.feed(overflow) }
        }
        await #expect(throws: DeviceToolError.tooManyRecords) { try await s.offlineRecords() }
        await s.close()
    }

    @Test func endsOnAFullLastBlockAfterTheTesterStopsAnswering() async throws {
        // 14 points are exactly one 56-byte block; the tester sends nothing after it.
        let answered = OSAllocatedUnfairLock(initialState: 0)
        let s = try await connected { p, t in
            switch p[2] {
            case 9: t.feed(reply(9, [1] + "05-10MS.".utf8 + [0, 14]))
            case 10: t.feed(reply(10, [0] + Array(0..<56)))
            case 11: answered.withLock { $0 += 1 }
            default: break
            }
        }
        let record = try #require(try await s.offlineRecords().first)
        let bytes = try await s.download(record)
        await s.close()
        #expect(bytes == Data(0..<56))
        #expect(answered.withLock { $0 } == 2)
    }

    @Test func sizeCheckAllowsTheWrappedSixteenBitCount() {
        let record = OfflineRecord(index: 0, name: "01-10MS.bin", points: 1, issue: nil, prefix: [])
        #expect(record.matchesSize(4))
        #expect(record.matchesSize((65_536 + 1) * 4))
        #expect(record.matchesSize(6))
        #expect(!record.matchesSize(8))
        #expect(!record.matchesSize(0))
    }

    @Test func rejectsOutOfOrderFileChunks() async throws {
        let s = try await connected { p, t in
            if p[2] == 9 { t.feed(reply(9, [1] + "02-1SEC.".utf8 + [0, 1])) }
            if p[2] == 10 { t.feed(reply(10, [1, 5, 6, 7, 8])) }
        }
        let list = try await s.offlineRecords()
        let first = try #require(list.first)
        await #expect(throws: DeviceToolError.invalidResponse) { try await s.download(first) }
        await s.close()
    }

    @Test func readsProfilesAndRoundTripsBackup() async throws {
        let s = try await connected { p, t in
            if p.starts(with: [0xa5, 0xa5, 1]) { t.feed(profile(1)); t.feed(profile(2)) }
        }
        let entries = try await s.markerProfiles()
        await s.close()
        #expect(entries.map(\.slot) == [1, 2])
        #expect(entries.first?.name == "Cable")
        #expect(entries.last?.words == [0x12000000, 0, 0, 2])
        let data = try MarkerProfile.backup(entries)
        #expect(try MarkerProfile.restore(data) == entries)
        #expect(throws: DeviceToolError.self) { try MarkerProfile.restore(Data("[]".utf8)) }
        #expect(throws: DeviceToolError.self) { try MarkerProfile(slot: 0, name: "x", words: [0, 0, 0, 0]) }
    }

    @Test func emptyProfilesHaveAnExplicitReply() async throws {
        let s = try await connected { p, t in
            if p.starts(with: [0xa5, 0xa5, 1]) { t.feed(report(from: [0xa5, 0xa5, 5, 0x88])) }
        }
        let profiles = try await s.markerProfiles()
        await s.close()
        #expect(profiles.isEmpty)
    }
}
