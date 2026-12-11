import AppKit
import QuickLookUI
import SwiftUI
import RykenAnalyzer
import RykenChart
import RykenData
import RykenFiles
import RykenProtocol

/// Finder preview of RYKEN recordings and protocol captures.
final class PreviewViewController: NSViewController, QLPreviewingController {
    override func loadView() { view = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: 460)) }

    func preparePreviewOfFile(at url: URL) async throws {
        let data = try Data(contentsOf: url)
        let stem = url.deletingPathExtension().lastPathComponent
        let content: AnyView
        switch url.pathExtension.lowercased() {
        case "rpd": content = AnyView(ProtocolPreview(log: try RykenFile.readProtocolLog(data, kind: .pd)))
        case "rud": content = AnyView(ProtocolPreview(log: try RykenFile.readProtocolLog(data, kind: .ufcs)))
        default:
            let rec = try RykenFile.readRecording(data, fallbackTitle: stem)
            content = AnyView(RecordingPreview(data: ChartData(recording: rec, pyramids: ChartData.pyramids(for: rec))))
        }
        let host = NSHostingView(rootView: content.padding(14))
        host.frame = view.bounds
        host.autoresizingMask = [.width, .height]
        view.addSubview(host)
    }
}

private struct RecordingPreview: View {
    let data: ChartData
    private let channels: [Channel] = [.voltage, .current, .power]

    var body: some View {
        let rec = data.recording
        let last = rec.isEmpty ? nil : rec[rec.count - 1]
        VStack(alignment: .leading, spacing: 8) {
            Text(rec.title).font(.headline)
            HStack(spacing: 14) {
                Text("\(rec.count) 点")
                Text("间隔 \(rec.intervalMs) ms")
                Text("时长 \(TimeText.elapsed(milliseconds: rec.time.last ?? 0))")
                if let last {
                    Text(String(format: "%.4f Ah", last.charge))
                    Text(String(format: "%.4f Wh", last.energy))
                }
            }
            .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            Canvas { ctx, size in
                guard !data.isEmpty else { return }
                let plot = CGRect(x: 40, y: 0, width: size.width - 44, height: size.height)
                let vp = Viewport(startMs: 0, endMs: max(Double(data.endMs), Viewport.minimumSpanMs), mode: .manual)
                let visible = 0..<data.count
                let colors: [Channel: Color] = [.voltage: .orange, .current: .blue, .power: .red]
                for lane in LanePlanner.layout(channels: channels, data: data, visible: visible, plot: plot,
                                               maxBuckets: Int(plot.width)) {
                    ctx.stroke(Path(lane.frame), with: .color(.secondary.opacity(0.3)), lineWidth: 0.5)
                    ctx.draw(Text("\(lane.lane.title) \(lane.ticks.last?.label ?? "") \(lane.lane.unit)").font(.caption2)
                        .foregroundStyle(.secondary), at: CGPoint(x: lane.frame.minX + 4, y: lane.frame.minY + 2), anchor: .topLeading)
                    for c in lane.channels {
                        var path = Path()
                        for seg in Polyline.segments(c, data: data, visible: visible, viewport: vp, lane: lane,
                                                     maxBuckets: Int(plot.width)) { path.addLines(seg) }
                        ctx.stroke(path, with: .color(colors[c] ?? .primary), lineWidth: 1)
                    }
                }
            }
        }
    }
}

private struct ProtocolPreview: View {
    let log: ProtocolLog

    var body: some View {
        let names = log.messages.prefix(200).map { m -> (String, String) in
            switch log.kind {
            case .pd: (m.time, PD.decode(m.bytes)?.name ?? String(localized: "无法解析"))
            case .ufcs: (m.time, UFCS.decode(m.bytes).map { UFCS.localized($0.commandName.isEmpty ? $0.kind : $0.commandName) } ?? String(localized: "无法解析"))
            }
        }
        VStack(alignment: .leading, spacing: 8) {
            Text(log.kind == .pd ? String(localized: "PD 抓包") : String(localized: "UFCS 抓包")).font(.headline)
            Text("\(log.messages.count) 条报文").foregroundStyle(.secondary)
            List(Array(names.enumerated()), id: \.offset) { k, row in
                HStack {
                    Text("\(k + 1)").frame(width: 36, alignment: .trailing).foregroundStyle(.secondary)
                    Text(row.0).frame(width: 100, alignment: .leading)
                    Text(row.1)
                }
                .font(.callout.monospacedDigit())
            }
        }
    }
}
