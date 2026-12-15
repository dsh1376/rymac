import Foundation
import Testing
@testable import RykenData
import RykenProtocol

func reading(v: Float = 5, i: Float = 1, temperature: UInt16? = 30) -> Reading {
    Reading(voltage: v, current: i, dPlus: 0.6, dMinus: 0.6, cc1: 1.6, cc2: 0, temperature: temperature, phoneBattery: 50)
}

@Suite struct TimeTextTests {
    @Test func elapsedFormatAndParseRoundTrip() {
        #expect(TimeText.elapsed(milliseconds: 3_723_045) == "01:02:03.045")
        #expect(TimeText.parse("01:02:03.045") == .elapsed(milliseconds: 3_723_045))
        #expect(TimeText.parse("125:00:00.5") == .elapsed(milliseconds: 450_000_500))
        #expect(TimeText.parse("garbage") == nil)
    }

    @Test func clockFieldsThatOverflowAreRejected() {
        #expect(TimeText.parse("9223372036854775807:00:00.000") == nil)
        #expect(TimeText.parse("0:0:9223372036854775807") == nil)
        #expect(TimeText.parse("2026-01-01 9223372036854775807:00:00") == nil)
        #expect(TimeText.parse("1000000000:00:00.000") == .elapsed(milliseconds: 3_600_000_000_000_000))
    }

    @Test func secondsWithoutDigitsAreRejected() {
        #expect(TimeText.parse("1:2:.") == nil)
        #expect(TimeText.parse("2026-01-01 1:2:..") == nil)
    }

    @Test func wallClockRoundTrip() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let d = cal.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 22, minute: 20, second: 5, nanosecond: 123_000_000))!
        let text = TimeText.wallClock(d, calendar: cal)
        #expect(text == "2026-12-10 22:20:05.123")
        guard case .wallClock(let back)? = TimeText.parse(text, calendar: cal) else { Issue.record("not parsed"); return }
        #expect(abs(back.timeIntervalSince(d)) < 0.001)
    }
}

@Suite struct EnergyShareTests {
    @Test func matchesOriginalRules() {
        #expect(energyShare([]).isEmpty)
        #expect(energyShare([1, 1, 1]) == [0, 0, 0])
        #expect(energyShare([2, 1]) == [0, 0])
        #expect(energyShare([.nan, 1]) == [0, 0])
        #expect(energyShare([1, 0.5, 1.333, 4]) == [0, 0, 11.1, 100])
    }
}

@Suite struct BatteryCapacityTests {
    @Test func convertsWattHoursUsingBatteryVoltageAndEfficiency() {
        #expect(estimatedMilliampHours(energyWh: 3.8, batteryVoltage: 3.8, efficiencyPercent: 90) == 900)
        #expect(estimatedMilliampHours(energyWh: 20, batteryVoltage: 4, efficiencyPercent: 80) == 4000)
        #expect(estimatedMilliampHours(energyWh: 0, batteryVoltage: 4, efficiencyPercent: 100) == 0)
    }

    @Test func invalidInputsProduceNoEstimate() {
        for invalid in [0.0, -1, .infinity, .nan] {
            #expect(estimatedMilliampHours(energyWh: 1, batteryVoltage: invalid, efficiencyPercent: 90) == nil)
            #expect(estimatedMilliampHours(energyWh: 1, batteryVoltage: 3.8, efficiencyPercent: invalid) == nil)
        }
        #expect(estimatedMilliampHours(energyWh: 1, batteryVoltage: 3.8, efficiencyPercent: 101) == nil)
        #expect(estimatedMilliampHours(energyWh: -1, batteryVoltage: 3.8, efficiencyPercent: 90) == nil)
        #expect(estimatedMilliampHours(energyWh: .nan, batteryVoltage: 3.8, efficiencyPercent: 90) == nil)
    }
}

@Suite struct RecorderTests {
    /// Frames every 8 ms (125/s, as the RK-X3 sends) for `seconds`.
    func feed(_ r: inout Recorder, seconds: Int, current: (Int64) -> Float = { _ in 1 }) {
        var ms: Int64 = 0
        while ms < Int64(seconds) * 1000 {
            r.add(reading(i: current(ms)), atMs: ms)
            ms += 8
        }
    }

    @Test func tenMillisecondBinsGiveOneHundredPointsPerSecond() {
        var r = Recorder(intervalMs: 10)
        feed(&r, seconds: 1)
        r.finish()
        #expect(r.recording.count == 100)
        #expect(r.recording.time.prefix(3) == [0, 10, 20])
        #expect(r.recording.framesRead == 125)
    }

    @Test func pointIsMeanOfItsBin() {
        var r = Recorder(intervalMs: 100)
        r.add(reading(v: 4), atMs: 0)
        r.add(reading(v: 6), atMs: 50)
        r.add(reading(v: 9), atMs: 100)
        #expect(r.recording.count == 1)
        #expect(r.recording[0].voltage == 5)
        r.finish()
        #expect(r.recording[1].voltage == 9)
    }

    @Test func chargeIntegratesEveryFrame() {
        var r = Recorder(intervalMs: 1000)
        feed(&r, seconds: 36)   // 1 A for 36 s = 0.01 Ah
        r.finish()
        let charge = r.recording[r.recording.count - 1].charge
        #expect(abs(charge - 0.01) < 0.0001)
        #expect(abs(r.recording[r.recording.count - 1].energy - 0.05) < 0.0005)
    }

    @Test func autoStopAfterConditionHolds() {
        var r = Recorder(intervalMs: 100)
        r.autoStop = AutoStop(quantity: .current, threshold: 0.1, seconds: 2)
        feed(&r, seconds: 5) { ms in ms < 1000 ? 1 : 0.05 }
        #expect(r.stopped)
        #expect(r.recording.elapsedMs >= 3000 && r.recording.elapsedMs < 3100)
    }

    @Test func longFrameGapBreaksTheLowCurrentStreak() {
        var r = Recorder(intervalMs: 1000)
        r.autoStop = AutoStop(quantity: .current, threshold: 1, seconds: 2)
        r.add(reading(), atMs: 0)
        r.add(reading(), atMs: 2500)
        #expect(!r.stopped)
        r.add(reading(), atMs: 4500)
        #expect(r.stopped)
        #expect(r.recording.elapsedMs == 4500)
    }

    @Test func byteLimitHalvesResolutionAndKeepsSpan() {
        var r = Recorder(intervalMs: 10, byteLimit: 54 * 300)
        feed(&r, seconds: 10)
        r.finish()
        #expect(r.recording.byteCount <= 54 * 300)
        #expect(r.recording.time.first == 0)
        #expect((r.recording.time.last ?? 0) > 9000)
    }

    @Test func halvingTheLongestIntervalKeepsItAtTheMaximum() {
        var rec = Recording(intervalMs: .max)
        rec.append(Point(timeMs: 0))
        rec.append(Point(timeMs: 1))
        rec.halveResolution()
        #expect(rec.intervalMs == .max)
        #expect(rec.time == [0])

        var r = Recorder(intervalMs: .max, byteLimit: 0)
        r.add(reading(), atMs: 0)
        r.finish()
        #expect(r.recording.intervalMs == .max)
        #expect(r.recording.count == 1)
    }

    @Test func timestampsStayOrderedWhenBinWidthChanges() {
        var r = Recorder(intervalMs: 100, byteLimit: Recording().byteCountPerPoint * 8)
        for ms in stride(from: Int64(0), through: 1200, by: 10) {
            r.add(reading(), atMs: ms)
        }
        r.finish()
        #expect(r.recording.intervalMs == 200)
        #expect(r.recording.time == [0, 200, 400, 600, 800, 900, 1100])
        #expect(r.recording.framesRead == 121)
    }

    @Test func missingTemperatureIsNaNInValues() {
        var r = Recorder(intervalMs: 10)
        r.add(reading(temperature: nil), atMs: 0)
        r.finish()
        #expect(r.recording[0].temperature == nil)
        #expect(r.recording.values(.temperature)[0].isNaN)
    }
}

@Suite struct PyramidTests {
    @Test func bucketsMatchBruteForce() {
        var g = SystemRandomNumberGenerator()
        let values = (0..<10_007).map { _ in Float.random(in: -5...5, using: &g) }
        let p = MinMaxPyramid(values)
        for (range, maxBuckets) in [(0..<10_007, 100), (123..<4567, 37), (5000..<5003, 10), (9000..<10_007, 1)] {
            let buckets = p.buckets(in: range, maxBuckets: maxBuckets)
            #expect(buckets.count <= 2 * maxBuckets + 2)
            for (k, b) in buckets.enumerated() {
                let end = k + 1 < buckets.count ? buckets[k + 1].start : range.upperBound
                let slice = values[max(b.start, 0)..<min(end, values.count)]
                #expect(b.min == slice.min() && b.max == slice.max())
            }
            #expect(buckets.first!.start <= range.lowerBound)
        }
    }

    @Test func nanIsSkipped() {
        let p = MinMaxPyramid([.nan, 3, .nan, 1])
        let b = p.buckets(in: 0..<4, maxBuckets: 1)
        #expect(b.count == 1 && b[0].min == 1 && b[0].max == 3)
    }
}
