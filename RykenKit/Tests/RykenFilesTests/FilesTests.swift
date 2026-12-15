import Foundation
import Testing
import RykenData
@testable import RykenFiles
import RykenProtocol

let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Fixtures")

@Suite struct RecordingFileTests {
    @Test func readsTauriExportFromRealDevice() throws {
        let data = try Data(contentsOf: fixtures.appendingPathComponent("tauri-export-1012.rdb"))
        let rec = try RykenFile.readRecording(data, fallbackTitle: "x")
        #expect(rec.count == 1012)
        #expect(rec.title == "Real-time Test Chart")
        #expect(rec.intervalMs == 200)
        #expect(rec.framesRead == 1012 && rec.elapsedMs == 63927)
        let first = rec[0]
        #expect(first.timeMs == 8)
        #expect(first.dPlus == 3.135 && first.dMinus == 2.959 && first.cc2 == 0.001)
        #expect(first.temperature == 29)
        #expect(rec.time.last == 16_000)
        #expect(Set((0..<rec.count).compactMap { rec[$0].temperature }) == [29, 30])
    }

    @Test func writeThenReadKeepsEveryField() throws {
        var rec = Recording(title: "Bench \"A\"", intervalMs: 100)
        for k in 0..<50 {
            var p = Point(timeMs: Int64(k) * 100)
            p.voltage = 20.1 + Float(k) / 100; p.current = 2.37; p.power = p.voltage * p.current
            p.dPlus = 2.91; p.dMinus = 2.81; p.cc1 = 1.64; p.cc2 = 0.17
            p.temperature = k % 7 == 0 ? nil : 32; p.phoneBattery = 87.5
            p.charge = Float(k) * 0.001; p.energy = Float(k) * 0.02
            rec.append(p)
        }
        rec.framesRead = 625
        rec.elapsedMs = 5000
        let data = RykenFile.write(rec)
        #expect(data.first != UInt8(ascii: "{"))
        let back = try RykenFile.readRecording(data, fallbackTitle: "x")
        #expect(back.title == rec.title && back.intervalMs == 100)
        #expect(back.framesRead == 625 && back.elapsedMs == 5000)
        #expect(back.count == rec.count)
        for i in 0..<rec.count { #expect(back[i] == rec[i]) }
    }

    @Test func writtenFileUsesOriginalKeys() throws {
        var rec = Recording()
        rec.append(Point(timeMs: 0))
        let object = try #require(RykenFile.decode(RykenFile.write(rec)) as? [String: Any])
        #expect(Set(object.keys) == ["chartTitle", "count", "created_at", "data", "pollInterval", "stats", "type", "version"])
        let record = try #require((object["data"] as? [[String: Any]])?.first)
        #expect(Set(record.keys) == ["voltage", "current", "power", "d_plus", "d_minus", "cc1", "cc2",
                                     "temperature", "phone_power", "charge", "energy", "time"])
    }

    @Test func plainJSONFromEarlyTauriBuildsOpens() throws {
        let json = #"{"chartTitle":"t","data":[{"voltage":5,"current":1,"dPlus":0.6,"time":"00:00:01.000"}]}"#
        let rec = try RykenFile.readRecording(Data(json.utf8), fallbackTitle: "x")
        #expect(rec.count == 1 && rec[0].dPlus == 0.6 && rec[0].power == 5 && rec[0].timeMs == 1000)
    }

    @Test func wallClockTimesSetStartDate() throws {
        let json = #"{"data":[{"time":"2026-12-10 22:20:00.000"},{"time":"2026-12-10 22:20:01.250"}]}"#
        let rec = try RykenFile.readRecording(Data(json.utf8), fallbackTitle: "x")
        #expect(rec.timeStyle == .wallClock && rec.time == [0, 1250])
    }

    @Test(arguments: [("2025-03-09T09:59:59Z", "2025-03-09T10:00:00Z"),
                      ("2025-11-02T08:59:59Z", "2025-11-02T09:00:00Z")])
    func systemTimeRecordingRoundTripsAcrossDaylightSavingChange(start: String, end: String) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let iso = ISO8601DateFormatter()
        let startDate = try #require(iso.date(from: start))
        let endDate = try #require(iso.date(from: end))
        var rec = Recording(intervalMs: 1000, startDate: startDate, timeStyle: .wallClock)
        rec.append(Point(timeMs: 0))
        rec.append(Point(timeMs: Int64(endDate.timeIntervalSince(startDate) * 1000)))
        let encoded = RykenFile.write(rec, createdAt: endDate, calendar: calendar)
        let reopened = try RykenFile.readRecording(encoded, fallbackTitle: "x", calendar: calendar)
        #expect(reopened.startDate == startDate)
        #expect(reopened.time == [0, 1000])
    }

    @Test func outOfRangeNumbersAndTimesFallBack() throws {
        let json = #"{"pollInterval":9223372036854775807,"data":["#
            + #"{"time":"2026-01-01 00:00:00.000","temperature":-1e19},"#
            + #"{"time":"999999999-01-01 00:00:00.000","temperature":1e300},"#
            + #"{"time":"9223372036854775807:00:00.000"},{}]}"#
        let rec = try RykenFile.readRecording(Data(json.utf8), fallbackTitle: "x")
        #expect(rec.intervalMs == 200)
        #expect(rec.time == [0, 200, 400, 600])
        #expect(rec[0].temperature == 0)
    }

    @Test func randomBytesAreADecodeError() {
        #expect(throws: RykenFile.ReadError.notUTF8) {
            try RykenFile.readRecording(Data([0xC3, 0x28 ^ 0x55, 0xFF, 0xFE].map { $0 ^ 0x55 }), fallbackTitle: "x")
        }
    }

    @Test func protocolFileIsRejectedAsRecording() {
        let data = RykenFile.write(ProtocolLog(kind: .pd), framesRead: 0, elapsedMs: 0)
        #expect(throws: RykenFile.ReadError.wrongType("protocol_pd")) { try RykenFile.readRecording(data, fallbackTitle: "x") }
    }
}

@Suite struct ProtocolFileTests {
    @Test func roundTrip() throws {
        let log = ProtocolLog(kind: .ufcs,
                              messages: [ProtocolMessage(bytes: [0x10, 0x20, 0xFF], time: "00:00:01.000", voltage: 9, current: 2)],
                              bus: [BusSample(voltage: 9, current: 2, cc1: 1.6, cc2: 0, dPlus: 0.6, dMinus: 0.6, time: "00:00:01.000")])
        let data = RykenFile.write(log, framesRead: 10, elapsedMs: 1000)
        let object = try #require(RykenFile.decode(data) as? [String: Any])
        #expect(object["type"] as? String == "protocol_ufcs" && object["protocolType"] as? String == "UFCS")
        #expect(try RykenFile.readProtocolLog(data, kind: .ufcs) == log)
        #expect(throws: RykenFile.ReadError.self) { try RykenFile.readProtocolLog(data, kind: .pd) }
    }
}

@Suite struct BinAndCSVTests {
    @Test func binIntervalFromStem() {
        #expect(RykenFile.binIntervalMs(stem: "log_100ms") == 100)
        #expect(RykenFile.binIntervalMs(stem: "LOG2SEC") == 2000)
        #expect(RykenFile.binIntervalMs(stem: "plain") == 1000)
        #expect(RykenFile.binIntervalMs(stem: "noDigitsMS") == 1000)
        #expect(RykenFile.binIntervalMs(stem: "86400SEC") == 86_400_000)
    }

    @Test func binIntervalLongerThanADayUsesTheDefault() {
        #expect(RykenFile.binIntervalMs(stem: "9223372036854775807SEC") == 1000)
        #expect(RykenFile.binIntervalMs(stem: "86401SEC") == 1000)
        let interval = RykenFile.binIntervalMs(stem: "9223372036854775807MS")
        #expect(interval == 1000)
        #expect(RykenFile.readBin(Data(count: 12), title: "t", intervalMs: interval).time == [0, 1000, 2000])
    }

    @Test func binRecordsDecodeAndAccumulate() {
        // 5.000 V / 1.000 A, then -0.100 V / 2.000 A, at 1 s intervals.
        let data = Data([0x13, 0x88, 0x03, 0xE8, 0xFF, 0x9C, 0x07, 0xD0, 0xAA])
        let rec = RykenFile.readBin(data, title: "t", intervalMs: 1000)
        #expect(rec.count == 2)
        #expect(rec[0].voltage == 5 && rec[0].current == 1 && rec[1].voltage == -0.1)
        #expect(abs(rec[1].charge - 3.0 / 3600) < 1e-7)
        #expect(rec.time == [0, 1000] && rec.elapsedMs == 1000)
    }

    @Test func csvHasHeaderAndEmptyMissingTemperature() {
        var rec = Recording(title: "T")
        var p = Point(timeMs: 0); p.voltage = 5; p.temperature = nil
        rec.append(p)
        let lines = RykenFile.csv(rec).split(separator: "\n")
        #expect(lines[0] == "# T")
        #expect(lines[1].hasPrefix("time,voltage,current"))
        #expect(lines[2] == "00:00:00.000,5.00000,0.00000,0.00000,0.00,0.00,0.00,0.00,,0.0,0.00000,0.00000,0.0")
    }
}
