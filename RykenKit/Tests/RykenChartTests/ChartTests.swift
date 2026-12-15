import CoreGraphics
import Foundation
import Testing
import RykenData
@testable import RykenChart

func makeData(count: Int, stepMs: Int64 = 100, voltage: (Int) -> Float = { _ in 5 }) -> ChartData {
    var rec = Recording(intervalMs: Int(stepMs))
    for i in 0..<count {
        var p = Point(timeMs: Int64(i) * stepMs)
        p.voltage = voltage(i)
        p.current = 1
        p.energy = Float(i)
        p.charge = Float(i) / 10
        p.temperature = i % 2 == 0 ? 30 : nil
        rec.append(p)
    }
    return ChartData(recording: rec, pyramids: ChartData.pyramids(for: rec))
}

@Suite struct ViewportTests {
    @Test func peakFocusIncludesFirstAndLastFrameAndStopsFollowing() {
        var viewport = Viewport(mode: .latest)
        viewport.focus(at: 0, intervalMs: 100, dataEndMs: 90_000)
        #expect(viewport.startMs == 0)
        #expect(viewport.mode == .manual)
        viewport.focus(at: 90_087, intervalMs: 100, dataEndMs: 90_000)
        #expect(viewport.endMs >= 90_087)
        #expect(viewport.startMs < 90_000)
        viewport.track(dataEndMs: 150_000)
        #expect(viewport.endMs < 150_000)
    }

    @Test func peakMarkerExtendsOnlyItsOwnLane() throws {
        let data = makeData(count: 2)
        let lanes = LanePlanner.layout(channels: [.voltage, .power], data: data, visible: 0..<2,
                                       plot: CGRect(x: 0, y: 0, width: 500, height: 500), maxBuckets: 500,
                                       marker: (.power, 30))
        #expect(lanes[0].hi < 30)
        #expect(lanes[1].hi >= 30)
    }

    @Test func recordingIndexTracksNewPointsChannelChangesAndMerges() {
        var rec = makeData(count: 6, voltage: { Float($0) }).recording
        let index = RecordingIndex()
        _ = index.data(for: rec, channels: [.voltage, .power])
        rec.append(Point(timeMs: 600))
        let data = index.data(for: rec, channels: [.voltage, .energyShare])
        #expect(data.pyramids[.voltage] == MinMaxPyramid(rec.values(.voltage)))
        #expect(data.pyramids[.energy] == MinMaxPyramid(rec.values(.energy)))
        rec.halveResolution()
        let merged = index.data(for: rec, channels: [.voltage])
        #expect(merged.pyramids[.voltage] == MinMaxPyramid(rec.values(.voltage)))
    }

    @Test func fitKeepsTheWholeRecordingInViewAsItGrows() {
        var viewport = Viewport()
        viewport.track(dataEndMs: 1000)
        #expect(viewport.startMs == 0 && viewport.endMs == 1000)
        viewport.track(dataEndMs: 12_000)
        #expect(viewport.startMs == 0 && viewport.endMs == 12_000)
        viewport.fit(dataEndMs: 12_000)
        viewport.track(dataEndMs: 45_000)
        #expect(viewport.startMs == 0)
        #expect(viewport.endMs == 45_000)
    }

    @Test func zoomHoldsTheChosenRangeUntilShowingTheWholeRecordingAgain() {
        var viewport = Viewport()
        viewport.track(dataEndMs: 60_000)
        viewport.pan(byPixels: 200, width: 1000, dataEndMs: 60_000)
        #expect(viewport.mode == .entireRecording)
        viewport.zoom(by: 2, anchorX: 1000, width: 1000, dataEndMs: 60_000)
        viewport.track(dataEndMs: 90_000)
        #expect(viewport.mode == .manual)
        #expect(viewport.startMs == 30_000 && viewport.endMs == 60_000)
        viewport.fit(dataEndMs: 90_000)
        viewport.track(dataEndMs: 120_000)
        #expect(viewport.mode == .entireRecording)
        #expect(viewport.startMs == 0 && viewport.endMs == 120_000)
    }

    @Test func followFromTheWholeRecordingUsesARecentWindow() {
        var viewport = Viewport()
        viewport.track(dataEndMs: 60_000)
        viewport.toggleFollow(dataEndMs: 60_000)
        #expect(viewport.mode == .latest)
        #expect(viewport.startMs == 50_000 && viewport.endMs == 60_000)
        viewport.track(dataEndMs: 80_000)
        #expect(viewport.startMs == 70_000 && viewport.endMs == 80_000)
        viewport.toggleFollow(dataEndMs: 80_000)
        viewport.track(dataEndMs: 90_000)
        #expect(viewport.mode == .manual)
        #expect(viewport.startMs == 70_000 && viewport.endMs == 80_000)
    }

    @Test func zoomKeepsAnchorTime() {
        var v = Viewport(startMs: 0, endMs: 10_000, mode: .manual)
        let anchor = v.ms(forX: 250, width: 1000)
        v.zoom(by: 2, anchorX: 250, width: 1000, dataEndMs: 10_000)
        #expect(v.spanMs == 5000)
        #expect(abs(v.ms(forX: 250, width: 1000) - anchor) < 1e-9)
    }

    @Test func zoomOutIsLimitedToData() {
        var v = Viewport(startMs: 2000, endMs: 4000, mode: .manual)
        v.zoom(by: 0.01, anchorX: 500, width: 1000, dataEndMs: 10_000)
        #expect(v.startMs == 0 && v.endMs == 10_000)
        v.zoom(by: 1e9, anchorX: 500, width: 1000, dataEndMs: 10_000)
        #expect(v.spanMs == Viewport.minimumSpanMs)
    }

    @Test func panClampsAndControlsFollow() {
        var v = Viewport(startMs: 5000, endMs: 10_000, mode: .latest)
        v.pan(byPixels: -500, width: 1000, dataEndMs: 10_000)
        #expect(v.startMs == 2500 && v.mode == .manual)
        v.pan(byPixels: -10_000, width: 1000, dataEndMs: 10_000)
        #expect(v.startMs == 0 && v.endMs == 5000)
        v.pan(byPixels: 10_000, width: 1000, dataEndMs: 10_000)
        #expect(v.endMs == 10_000 && v.mode == .latest)
    }

    @Test func trackMovesWindowWithData() {
        var v = Viewport(startMs: 0, endMs: 10_000, mode: .latest)
        v.track(dataEndMs: 8000)
        #expect(v.startMs == 0 && v.endMs == 10_000)
        v.track(dataEndMs: 25_000)
        #expect(v.startMs == 15_000 && v.endMs == 25_000)
        v.toggleFollow(dataEndMs: 25_000)
        v.track(dataEndMs: 40_000)
        #expect(v.endMs == 25_000)
    }
}

@Suite struct TickTests {
    @Test func niceRangeUsesOneTwoFiveSteps() {
        let n = Ticks.nice(lo: 0.13, hi: 4.87, target: 5)
        #expect(n.step == 1)
        #expect(n.lo == 0 && n.hi == 5)
        let flat = Ticks.nice(lo: 5, hi: 5)
        #expect(flat.lo < 5 && flat.hi > 5)
    }

    @Test func valueLabelsHaveEnoughDecimals() {
        let t = Ticks.values(lo: 0, hi: 0.1, step: 0.02)
        #expect(t.map(\.label) == ["0.00", "0.02", "0.04", "0.06", "0.08", "0.10"])
    }

    @Test func timeTicksAreSpacedAndLabelled() {
        let t = Ticks.time(startMs: 0, endMs: 600_000, width: 1000)
        #expect(t.first?.label == "0:00")
        let gap = t[1].value - t[0].value
        #expect(gap / 600_000 * 1000 >= 90)
        #expect(t.contains { $0.label == "5:00" })
        let fine = Ticks.time(startMs: 1000, endMs: 1100, width: 1000)
        #expect(fine.first?.label == "0:01.000")
    }

    @Test func ticksOutsideTheIntegerRangeDoNotTrap() {
        #expect(Ticks.values(lo: 0, hi: 1, step: .infinity).isEmpty)
        #expect(!Ticks.time(startMs: 9.2e18, endMs: 9.3e18, width: 800).isEmpty)
    }
}

@Suite struct ChartDataTests {
    @Test func indexLookupAndNearest() {
        let d = makeData(count: 100)
        #expect(d.index(atOrAfter: 250) == 3)
        #expect(d.indexRange(startMs: 250, endMs: 520) == 2..<7)
        #expect(d.nearestIndex(to: 349) == 3)
        #expect(d.nearestIndex(to: 351) == 4)
        #expect(d.nearestIndex(to: 1e9) == 99)
    }

    @Test func energyShareMatchesRecordingRule() {
        let d = makeData(count: 11)
        let expected = energyShare(d.recording.values(.energy))
        #expect((0..<11).map { d.value(.energyShare, at: $0) } == expected)
        let b = d.buckets(.energyShare, in: 0..<11, maxBuckets: 100)
        #expect(b.last?.max == 100)
    }

    @Test func missingTemperatureIsNaN() {
        let d = makeData(count: 4)
        #expect(d.value(.temperature, at: 0) == 30)
        #expect(d.value(.temperature, at: 1).isNaN)
    }
}

@Suite struct LaneAndPolylineTests {
    @Test func lanesGroupChannelsByUnit() {
        let d = makeData(count: 50)
        let lanes = LanePlanner.layout(channels: [.voltage, .current, .dPlus, .cc1], data: d, visible: 0..<50,
                                       plot: CGRect(x: 0, y: 0, width: 500, height: 313), gap: 14, maxBuckets: 500)
        #expect(lanes.map(\.lane) == [.voltage, .current, .dataLines])
        #expect(lanes[2].channels == [.dPlus, .cc1])
        #expect(lanes[0].frame.height == 95)
        #expect(lanes[0].lo <= 5 && lanes[0].hi >= 5)
    }

    @Test func flatNoiseKeepsTheLaneMinimumSpan() {
        // An idle port: voltage jitters by a few mV around 0.
        let d = makeData(count: 50) { $0 % 7 == 0 ? 0.002 : 0 }
        let lane = LanePlanner.layout(channels: [.voltage], data: d, visible: 0..<50,
                                      plot: CGRect(x: 0, y: 0, width: 500, height: 200), maxBuckets: 500)[0]
        #expect(lane.lo == 0)
        #expect(lane.hi >= Lane.voltage.minimumSpan)
        #expect(lane.ticks.count <= 6)
    }

    @Test func denseDataBecomesMinMaxSegments() {
        let d = makeData(count: 100_000, stepMs: 10) { $0 == 50_000 ? 20 : 5 }
        let v = Viewport(startMs: 0, endMs: 1_000_000, mode: .manual)
        let lane = LanePlanner.layout(channels: [.voltage], data: d, visible: 0..<d.count,
                                      plot: CGRect(x: 0, y: 0, width: 800, height: 200), maxBuckets: 800)[0]
        let segs = Polyline.segments(.voltage, data: d, visible: 0..<d.count, viewport: v, lane: lane, maxBuckets: 800)
        let points = segs.flatMap { $0 }
        #expect(points.count <= 4 * 800)
        #expect(points.contains { $0.y == lane.y(20) }) // the spike survives reduction
    }

    @Test func nanSplitsTheLine() {
        let d = makeData(count: 6)
        let v = Viewport(startMs: 0, endMs: 500, mode: .manual)
        let lane = LanePlanner.layout(channels: [.temperature], data: d, visible: 0..<6,
                                      plot: CGRect(x: 0, y: 0, width: 600, height: 100), maxBuckets: 600)[0]
        let segs = Polyline.segments(.temperature, data: d, visible: 0..<6, viewport: v, lane: lane, maxBuckets: 600)
        #expect(segs.count == 3)
    }
}

@Suite struct RangeStatsTests {
    @Test func statsOverSelection() {
        let d = makeData(count: 10) { Float($0) }
        let s = RangeStats.compute(d, range: 2..<6, channels: [.voltage, .temperature])!
        #expect(s.pointCount == 4)
        #expect(s.durationMs == 300)
        #expect(s.values[.voltage] == .init(min: 2, max: 5, mean: 3.5))
        #expect(s.values[.temperature]?.mean == 30)
        #expect(abs(s.charge - 0.3) < 1e-6)
        #expect(s.energy == 3)
    }
}
