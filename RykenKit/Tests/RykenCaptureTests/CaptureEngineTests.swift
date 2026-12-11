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
    let (stream, c) = AsyncStream.makeStream(of: DeviceEvent.self)
    for e in events { c.yield(e) }
    c.finish()
    await engine.consume(stream)
    return engine
}

/// Frames every 8 ms, as the tester sends them, starting at t = 0.
func frames(count: Int, v: Float = 5, i: Float = 1) -> [DeviceEvent] {
    (0..<count).map { .reading(reading(v, i), uptimeNanoseconds: 1_000_000_000 + UInt64($0) * 8_000_000) }
}

@Suite struct CaptureEngineTests {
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
