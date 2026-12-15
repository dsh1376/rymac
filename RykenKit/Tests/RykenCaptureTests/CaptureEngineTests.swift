import Foundation
import Testing
import RykenData
import RykenDevice
import RykenProtocol
@testable import RykenCapture

func reading(_ v: Float, _ i: Float) -> Reading {
    Reading(voltage: v, current: i, dPlus: 0, dMinus: 0, cc1: 0, cc2: 0, temperature: 30, phoneBattery: 0)
}

/// Runs `events` through a fresh engine that started recording at t = 0.
func run(_ events: [DeviceEvent], intervalMs: Int = 100, autoStop: AutoStop? = nil,
         protocolKind: ProtocolKind? = nil) async -> CaptureEngine {
    let engine = CaptureEngine()
    engine.startRecording(intervalMs: intervalMs, autoStop: autoStop, startNs: 1_000_000_000)
    if let protocolKind { engine.startProtocolCapture(kind: protocolKind, startNs: 1_000_000_000) }
    await feed(events, to: engine)
    return engine
}

private func feed(_ events: [DeviceEvent], to engine: CaptureEngine) async {
    let (stream, c) = AsyncStream.makeStream(of: DeviceEvent.self)
    for e in events { c.yield(e) }
    c.finish()
    await engine.consume(stream)
}

/// Frames every 8 ms, as the tester sends them, starting at t = 0.
func frames(count: Int, v: Float = 5, i: Float = 1) -> [DeviceEvent] {
    (0..<count).map { .reading(reading(v, i), uptimeNanoseconds: 1_000_000_000 + UInt64($0) * 8_000_000) }
}

@Suite struct CaptureEngineTests {
    @Test func protocolMessageIDsSurviveBufferTrimmingAndCaptureRestart() async throws {
        let engine = CaptureEngine()
        engine.startProtocolCapture(kind: .pd, startNs: 0)
        let limit = CaptureEngine.protocolMessageLimit
        await feed((0...limit).map { index in
            .protocolMessage([UInt8(truncatingIfNeeded: index)], uptimeNanoseconds: UInt64(index) * 1_000_000)
        }, to: engine)
        let status = try #require(engine.snapshot().protocolCapture)
        #expect(status.firstMessageID == limit / 4)
        #expect(status.firstMessageID + status.messageCount == limit + 1)
        let firstID = engine.withProtocolLog { _, firstID in firstID }
        #expect(firstID == limit / 4)
        _ = engine.stopProtocolCapture()
        engine.startProtocolCapture(kind: .pd, startNs: 0)
        #expect(engine.snapshot().protocolCapture?.firstMessageID == limit + 1)
    }

    @Test func liveTraceAndAveragesContinueAcrossRecordingBoundaries() async throws {
        let engine = CaptureEngine()
        let origin: UInt64 = 1_000_000_000
        func sample(_ voltage: Float, _ current: Float, at ms: UInt64) -> DeviceEvent {
            .reading(reading(voltage, current), uptimeNanoseconds: origin + ms * 1_000_000)
        }

        await feed([sample(6, 1, at: 0), sample(9, 2, at: 100)], to: engine)
        #expect(engine.snapshot().recording == nil)
        let firstAverages = try #require(engine.snapshot().averages)
        #expect(firstAverages.voltage == 7.5)
        #expect(firstAverages.current == 1.5)
        #expect(firstAverages.power == 12)
        let firstMaximums = try #require(engine.snapshot().maximums)
        #expect(firstMaximums.voltage == 9)
        #expect(firstMaximums.current == 2)
        #expect(firstMaximums.power == 18)
        #expect(engine.withLiveTrace { trace, _ in trace.time } == [0])
        let startDate = try #require(engine.snapshot().liveTrace?.startDate)

        engine.startRecording(intervalMs: 100, startNs: origin + 200_000_000)
        await feed([sample(3, 3, at: 200), sample(5, 3, at: 300)], to: engine)
        let recording = try #require(engine.stopRecording())
        #expect(recording.time == [0, 100])
        #expect(recording.values(.power) == [9, 15])

        await feed([sample(12, 1, at: 400), sample(8, 3, at: 500)], to: engine)
        #expect(engine.snapshot().recording == nil)
        let finalAverages = try #require(engine.snapshot().averages)
        #expect(finalAverages.voltage == Float(43) / 6)
        #expect(finalAverages.current == Float(13) / 6)
        #expect(finalAverages.power == 14)
        let finalMaximums = try #require(engine.snapshot().maximums)
        #expect(finalMaximums.voltage == 12)
        #expect(finalMaximums.current == 3)
        #expect(finalMaximums.power == 24)
        #expect(engine.snapshot().liveTrace?.startDate == startDate)
        #expect(engine.snapshot().liveTrace?.lastPointMs == 400)
        #expect(engine.withLiveTrace { trace, _ in trace.values(.power) } == [6, 18, 9, 15, 12])
        #expect(engine.withLiveTrace { trace, pyramids in pyramids[.power]?.count == trace.count } == true)
        #expect(CaptureEngine().snapshot().averages == nil)
        #expect(CaptureEngine().snapshot().maximums == nil)
    }

    @Test func resetClearsOnlyConnectionAndExcludesQueuedFrames() async throws {
        let engine = await run(frames(count: 26, v: 20, i: 3), protocolKind: .pd)
        let before = engine.snapshot()
        engine.resetConnectionTrace(at: 1_300_000_000)
        let empty = engine.snapshot()
        #expect(empty.latest == before.latest)
        #expect(empty.recording == before.recording)
        #expect(empty.protocolCapture == before.protocolCapture)
        #expect(empty.connectionStats.peaks == nil)
        #expect(empty.connectionStats.maximums == nil)
        #expect(empty.connectionStats.averages == nil)
        #expect(empty.averages == nil && empty.maximums == nil)
        #expect(empty.liveTrace == nil)
        #expect(engine.withLiveTrace { rec, _ in rec.count } == nil)
        await feed([
            .reading(reading(12, 4), uptimeNanoseconds: 1_299_999_999),
            .reading(reading(5, 2), uptimeNanoseconds: 1_310_000_000),
            .reading(reading(5, 1), uptimeNanoseconds: 1_410_000_000),
        ], to: engine)
        let stats = engine.snapshot().connectionStats
        #expect(stats.maximums?.power.value == 10)
        #expect(stats.peaks?.power.timeMs == 0)
        #expect(stats.peaks?.power.reading.power == 10)
        #expect(stats.averages?.power == 5)
        #expect(engine.withLiveTrace { rec, _ in rec.time } == [0])
        #expect(engine.withLiveTrace { _, index in index[.power]?.count } == 1)
        let finished = try #require(engine.finishRecording())
        #expect(finished.recording.framesRead == 29)
        #expect(finished.stats.peaks?.power.reading.power == 60)
        #expect(finished.stats.maximums?.power.value == 60)
        #expect(finished.recording.time == [0, 100, 200, 300, 400])
    }

    @Test func curveMaximumAndPeakUseDifferentSamples() async throws {
        let engine = await run([
            .reading(reading(10, 3), uptimeNanoseconds: 1_000_000_000),
            .reading(reading(10, 1), uptimeNanoseconds: 1_020_000_000),
            .reading(reading(12, 2), uptimeNanoseconds: 1_100_000_000),
        ])
        let stats = engine.snapshot().connectionStats
        #expect(stats.maximums?.power.value == 20)
        #expect(stats.maximums?.power.timeMs == 0)
        #expect(stats.peaks?.power.reading == reading(10, 3))
        #expect(stats.peaks?.voltage.timeMs == 100)
        #expect(stats.averages?.power == 21.2)
        #expect(stats.averages?.voltage == 11.6)
        #expect(stats.averages?.current == 1.8)
        let finished = try #require(engine.finishRecording())
        #expect(finished.stats.maximums?.power.value == 24)
        #expect(finished.stats.maximums?.power.timeMs == 100)
        #expect(finished.stats.peaks?.current.timeMs == 0)
        #expect(finished.recording.values(.power) == [20, 24])
    }

    @Test func recordingScopeExcludesQueuedAndLaterFrames() async throws {
        let engine = await run([
            .reading(reading(20, 5), uptimeNanoseconds: 990_000_000),
            .reading(reading(5, 1), uptimeNanoseconds: 1_008_000_000),
            .reading(reading(5, 1), uptimeNanoseconds: 1_016_000_000),
        ])
        let active = try #require(engine.snapshot().recording)
        #expect(active.stats.maximums == nil)
        #expect(active.stats.peaks?.power.timeMs == 8)
        let finished = try #require(engine.finishRecording())
        await feed([.reading(reading(20, 6), uptimeNanoseconds: 2_000_000_000)], to: engine)
        #expect(engine.snapshot().connectionStats.peaks?.power.reading.power == 120)
        #expect(finished.stats.maximums?.power.value == 5)
        #expect(finished.stats.averages?.power == 5)
        #expect(finished.stats.peaks?.power.reading.power == 5)
        engine.startRecording(intervalMs: 20, startNs: 2_000_000_000)
        #expect(engine.snapshot().recording?.stats.peaks == nil)
        #expect(engine.snapshot().recording?.stats.averages == nil)
        #expect(engine.snapshot().connectionStats.peaks?.power.reading.power == 120)
    }

    @Test func autoStopIndexesBothBinsAndIgnoresLatePeaks() async throws {
        let engine = await run([
            .reading(reading(5, 1), uptimeNanoseconds: 1_000_000_000),
            .reading(reading(9, 0), uptimeNanoseconds: 2_000_000_000),
            .reading(reading(20, 4), uptimeNanoseconds: 2_008_000_000),
        ], autoStop: AutoStop(quantity: .power, threshold: 5, seconds: 1))
        let stats = try #require(engine.snapshot().recording?.stats)
        #expect(stats.maximums?.power.value == 5)
        #expect(stats.maximums?.voltage.value == 9)
        #expect(stats.peaks?.power.reading.power == 5)
        let finished = try #require(engine.finishRecording())
        #expect(finished.stats == stats)
    }

    @Test func mergedMaximaMatchExportAndWeightedAverageUsesIntegrationGap() async throws {
        let engine = CaptureEngine()
        engine.startRecording(intervalMs: 100, byteLimit: Recording().byteCountPerPoint * 3, startNs: 0)
        await feed([0, 100, 200, 300, 400, 5400].enumerated().map { i, ms in
            .reading(reading(i == 1 ? 10 : 1, 1), uptimeNanoseconds: UInt64(ms) * 1_000_000)
        }, to: engine)
        let finished = try #require(engine.finishRecording())
        let rec = finished.recording
        let peak = try #require(finished.stats.maximums?.power)
        #expect(rec.intervalMs > 100)
        #expect(peak.value == rec.values(.power).max())
        #expect(peak.value < 10)
        #expect(peak.timeMs == rec.time[0])
        #expect(finished.stats.peaks?.power.timeMs == 100)
        #expect(finished.stats.averages?.power == 1.375)
    }

    @Test func binsFramesAndKeepsPyramidsInStep() async {
        let engine = await run(frames(count: 126)) // 0…1000 ms
        let s = engine.snapshot()
        #expect(s.latest?.voltage == 5)
        #expect(s.recording?.pointCount == 10)
        #expect(s.recording?.framesRead == 126)
        let counts = engine.withRecording { rec, pyramids in
            (rec.count, Set(CaptureEngine.plottedChannels.map { pyramids[$0]!.count }))
        }
        #expect(counts?.0 == 10)
        #expect(counts?.1 == [10])
    }

    @Test func framesBeforeStartAreNotRecorded() async {
        let early: DeviceEvent = .reading(reading(9, 9), uptimeNanoseconds: 500_000_000)
        let engine = await run([early] + frames(count: 30))
        let maxV = engine.withRecording { rec, _ in rec.values(.voltage).max() }
        #expect(maxV == 5)
        #expect(engine.snapshot().recording?.framesRead == 30)
    }

    @Test func liveTotalsIncludeFramesInTheOpenBin() async throws {
        let engine = await run([
            .reading(reading(5, 1), uptimeNanoseconds: 1_000_000_000),
            .reading(reading(5, 1), uptimeNanoseconds: 1_500_000_000),
        ], intervalMs: 1000)
        let status = try #require(engine.snapshot().recording)
        #expect(status.pointCount == 0)
        #expect(status.charge == Float(0.5 / 3600))
        #expect(status.energy == Float(2.5 / 3600))

        let recording = try #require(engine.stopRecording())
        #expect(recording.values(.charge) == [status.charge])
        #expect(recording.values(.energy) == [status.energy])
    }

    @Test func stopReturnsRecordingWithLastBin() async {
        let engine = await run(frames(count: 30)) // 0…232 ms: bins 0, 100 complete, 200 partial
        let status = engine.snapshot().recording
        #expect(status?.pointCount == 2)
        #expect(status?.lastPointMs == 100 && status?.elapsedMs == 232)
        #expect(status?.wallClockStart == nil)
        let rec = engine.stopRecording()
        #expect(rec?.count == 3)
        #expect(engine.snapshot().recording == nil)
        #expect(engine.withRecording { r, _ in r.count } == nil)
    }

    @Test func liveStatusKeepsWallClockStart() {
        let engine = CaptureEngine()
        let start = Date(timeIntervalSince1970: 1234)
        engine.startRecording(intervalMs: 100, timeStyle: .wallClock, startDate: start)
        #expect(engine.snapshot().recording?.wallClockStart == start)
    }

    @Test func autoStopIsReported() async {
        let rule = AutoStop(quantity: .current, threshold: 0.05, seconds: 1)
        let engine = await run(frames(count: 200, v: 5, i: 0), autoStop: rule)
        #expect(engine.snapshot().recording?.autoStopped == true)
        // The frame at 1000 ms closes both the previous bin and the final partial bin.
        #expect(engine.snapshot().recording?.pointCount == 11)
        let indexedCounts = engine.withRecording { _, pyramids in
            Set(CaptureEngine.plottedChannels.map { pyramids[$0]?.count })
        }
        #expect(indexedCounts == [11])
    }

    @Test func frameRateStartsFreshAfterAStall() async {
        let engine = await run(frames(count: 150))
        #expect(engine.snapshot().framesPerSecond == 125)
        await feed([.stalled], to: engine)
        #expect(engine.snapshot().framesPerSecond == 0)

        func sample(_ ms: UInt64) -> DeviceEvent {
            .reading(reading(5, 1), uptimeNanoseconds: 6_000_000_000 + ms * 1_000_000)
        }
        await feed([sample(0), sample(500)], to: engine)
        #expect(engine.snapshot().framesPerSecond == 0)
        await feed([sample(1000)], to: engine)
        #expect(engine.snapshot().framesPerSecond == 2)
    }

    @Test func frameEarlierThanTheRateWindowStartsANewWindow() async {
        func sample(_ ms: UInt64) -> DeviceEvent {
            .reading(reading(5, 1), uptimeNanoseconds: 6_000_000_000 + ms * 1_000_000)
        }
        let engine = CaptureEngine()
        await feed([sample(2000), sample(1000), sample(1500)], to: engine)
        #expect(engine.snapshot().framesPerSecond == 0)
        // The window restarts at 1000 ms with the frames from there on.
        await feed([sample(2000)], to: engine)
        #expect(engine.snapshot().framesPerSecond == 2)
    }

    @Test func stallRestartsAutoStopWithoutLosingRecordedFrames() async throws {
        let rule = AutoStop(quantity: .power, threshold: 5, seconds: 1)
        func sample(_ ms: UInt64) -> DeviceEvent {
            .reading(reading(5, 1), uptimeNanoseconds: 1_000_000_000 + ms * 1_000_000)
        }
        let engine = await run([sample(0), sample(500), .stalled, sample(1500), sample(2499)], autoStop: rule)
        #expect(engine.snapshot().recording?.autoStopped == false)
        await feed([sample(2500)], to: engine)
        #expect(engine.snapshot().recording?.autoStopped == true)
        let recording = try #require(engine.stopRecording())
        #expect(recording.framesRead == 5)
        #expect(recording.elapsedMs == 2500)
    }

    @Test func pyramidsFollowResolutionHalving() async {
        let engine = CaptureEngine()
        // The limit allows 100 points, so 1600 points force several halvings.
        engine.startRecording(intervalMs: 10, byteLimit: Recording().byteCountPerPoint * 100, startNs: 0)
        let (stream, c) = AsyncStream.makeStream(of: DeviceEvent.self)
        for k in 0..<2_000 { c.yield(.reading(reading(Float(k % 7), 1), uptimeNanoseconds: UInt64(k) * 8_000_000)) }
        c.finish()
        await engine.consume(stream)
        let result = engine.withRecording { rec, pyramids in
            (rec.intervalMs, rec.count,
             CaptureEngine.plottedChannels.allSatisfy { pyramids[$0]! == MinMaxPyramid(rec.values($0)) })
        }
        #expect(result!.0 > 10)
        #expect(result!.1 <= 100)
        #expect(result!.2)
    }

    @Test(arguments: [ProtocolKind.pd, .ufcs])
    func protocolCaptureExcludesQueuedMessagesFromBeforeStart(_ kind: ProtocolKind) async throws {
        let engine = await run([
            .protocolMessage([0x01], uptimeNanoseconds: 999_999_999),
            .protocolMessage([0x02], uptimeNanoseconds: 1_000_000_000),
        ], protocolKind: kind)
        #expect(engine.snapshot().protocolCapture?.messageCount == 1)
        let log = try #require(engine.stopProtocolCapture())
        #expect(log.messages == [ProtocolMessage(bytes: [0x02], time: "00:00:00.000")])
    }

    @Test func protocolMessagesCarryTimeAndBusValues() async {
        let events: [DeviceEvent] = [
            .reading(reading(9, 2), uptimeNanoseconds: 1_000_000_000),
            .protocolMessage([0xE0, 0xA1, 0x11], uptimeNanoseconds: 1_250_000_000),
        ]
        let engine = await run(events, protocolKind: .pd)
        #expect(engine.snapshot().protocolCapture?.messageCount == 1)
        let log = engine.stopProtocolCapture()
        #expect(log?.messages.first?.time == "00:00:00.250")
        #expect(log?.messages.first?.voltage == 9)
        #expect(log?.messages.first?.current == 2)
        #expect(engine.snapshot().protocolCapture == nil)
    }

    @Test(arguments: [ProtocolKind.pd, .ufcs])
    func protocolCaptureKeepsPeriodicBusReadings(_ kind: ProtocolKind) async throws {
        let sample = Reading(voltage: 9, current: 2, dPlus: 0.6, dMinus: 0.5, cc1: 1.6, cc2: 0.1,
                             temperature: 30, phoneBattery: 0)
        let engine = await run([
            .reading(reading(20, 3), uptimeNanoseconds: 999_000_000),
            .reading(sample, uptimeNanoseconds: 1_000_000_000),
            .reading(reading(5, 1), uptimeNanoseconds: 1_008_000_000),
            .reading(reading(12, 3), uptimeNanoseconds: 1_104_000_000),
        ], protocolKind: kind)

        let bus = try #require(engine.stopProtocolCapture()?.bus)
        #expect(bus.map(\.time) == ["00:00:00.000", "00:00:00.104"])
        #expect(bus.map(\.voltage) == [9, 12])
        #expect(bus.first == BusSample(voltage: 9, current: 2, cc1: 1.6, cc2: 0.1,
                                       dPlus: 0.6, dMinus: 0.5, time: "00:00:00.000"))
    }

    @Test func stallAndEndAreReflected() async {
        let engine = await run([.stalled, .ended(.removed)])
        let s = engine.snapshot()
        #expect(s.stalled)
        #expect(s.ended == .removed)
    }
}
