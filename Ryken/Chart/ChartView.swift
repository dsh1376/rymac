import SwiftUI
import RykenCapture
import RykenChart
import RykenData

struct ChartMarker: Equatable, Identifiable {
    let id = UUID()
    let channel: Channel
    let value: Float
    let timeMs: Int64
    let intervalMs: Int
    let isPeak: Bool
}

/// Where a chart gets its points.
enum ChartSource {
    /// The current connection's measurements, read under the engine's lock on each draw.
    case live(CaptureEngine)
    case recording(CaptureEngine, finished: Recording?)
    /// A finished recording with prebuilt pyramids.
    case document(ChartData)

    var followsLatest: Bool {
        switch self {
        case .live, .recording(_, nil): true
        default: false
        }
    }

    func withData<T>(index: RecordingIndex, channels: [Channel], _ body: (ChartData) -> T) -> T? {
        switch self {
        case .live(let engine): engine.withLiveTrace { trace, pyr in body(ChartData(recording: trace, pyramids: pyr)) }
        case .recording(let engine, let finished):
            (finished ?? engine.recordingPoints()).map { body(index.data(for: $0, channels: channels)) }
        case .document(let data): body(data)
        }
    }
}

extension Channel {
    var color: Color {
        switch self {
        case .voltage: Color(red: 0.95, green: 0.55, blue: 0.10)
        case .current: Color(red: 0.20, green: 0.55, blue: 0.95)
        case .power: Color(red: 0.90, green: 0.25, blue: 0.35)
        case .dPlus: Color(red: 0.25, green: 0.75, blue: 0.45)
        case .dMinus: Color(red: 0.55, green: 0.40, blue: 0.90)
        case .cc1: Color(red: 0.10, green: 0.70, blue: 0.75)
        case .cc2: Color(red: 0.85, green: 0.45, blue: 0.75)
        case .temperature: Color(red: 0.85, green: 0.70, blue: 0.15)
        case .phoneBattery: Color(red: 0.45, green: 0.75, blue: 0.20)
        case .charge: Color(red: 0.35, green: 0.60, blue: 0.85)
        case .energy: Color(red: 0.75, green: 0.50, blue: 0.30)
        case .energyShare: Color(red: 0.60, green: 0.60, blue: 0.65)
        }
    }
}

/// Legend of the shown channels (click a chip to hide it) and a grouped
/// menu to add others. Replaces a row of twelve toggles that wrapped.
struct ChannelPicker: View {
    @Binding var selected: [Channel]

    var body: some View {
        HStack(spacing: 6) {
            ViewThatFits(in: .horizontal) {
                legend.fixedSize(horizontal: true, vertical: false)
                ScrollView(.horizontal) { legend }
                    .scrollIndicators(.hidden)
                    .frame(height: Theme.controlHeight)
            }
            Menu {
                Menu("曲线组合") {
                    ForEach(Channel.chartPresets, id: \.self) { preset in
                        Button { selected = preset } label: {
                            let name = preset.map(\.label).joined(separator: " / ")
                            if selected == preset {
                                Label(name, systemImage: "checkmark")
                            } else {
                                Text(name)
                            }
                        }
                    }
                }
                ForEach(Channel.groups, id: \.0) { group in
                    Section(group.0) {
                        ForEach(group.1, id: \.self) { c in
                            Toggle(c.label, isOn: Binding(get: { selected.contains(c) }, set: { _ in toggle(c) }))
                        }
                    }
                }
            } label: {
                Label("通道", systemImage: "plus")
            }
            .font(.caption)
            .controlSize(.small)
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .padding(.horizontal, 8).frame(height: Theme.controlHeight)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.chip).strokeBorder(.separator, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
            .help("选择显示的通道")
        }
    }

    private var legend: some View {
        HStack(spacing: 6) {
            ForEach(selected, id: \.self) { c in
                Button { toggle(c) } label: {
                    HStack(spacing: 5) {
                        Capsule().fill(c.color).frame(width: 10, height: 3)
                        Text(c.label)
                    }
                    .font(.caption)
                    .fixedSize()
                    .padding(.horizontal, 8).frame(height: Theme.controlHeight)
                    .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: Theme.Radius.chip))
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
                .help("隐藏\(c.label)")
            }
        }
    }

    private func toggle(_ c: Channel) {
        if selected.contains(c) { selected.removeAll { $0 == c } }
        else { selected = Channel.allCases.filter { selected.contains($0) || $0 == c } }
    }
}

/// Square icon button for the chart header, same height as the legend chips.
private struct ChartTool: View {
    let title: String
    let symbol: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(on ? Color.white : Color.secondary)
                .frame(width: 30, height: Theme.controlHeight)
                .background(on ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.fill.quaternary),
                            in: RoundedRectangle(cornerRadius: Theme.Radius.chip))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Lane chart with LOD drawing. Drag pans, scroll or pinch zooms (⌘/⌥ + wheel
/// on a mouse), shift-drag selects a range, double-click shows everything.
struct ChartView: View {
    let source: ChartSource
    /// Changes when the data changes; triggers a redraw.
    let version: Int
    /// Time of the newest point, for tracking and clamping.
    let dataEndMs: Double
    var startDate: Date?
    var isVisible = true
    var focus: ChartMarker?
    var resetConnection: (() -> Void)?
    @Binding var channels: [Channel]

    @State private var confirmingReset = false
    @State private var index = RecordingIndex()
    @State private var marker: ChartMarker?

    @State private var viewportState = Viewport()
    @State private var hoverX: CGFloat?
    @State private var selection: (start: Double, end: Double)?
    @State private var selectionAnchor: Double?
    @State private var size: CGSize = .zero

    static let insets = EdgeInsets(top: 12, leading: 58, bottom: 22, trailing: 12)

    private var viewport: Viewport {
        get {
            var viewport = viewportState
            viewport.track(dataEndMs: dataEndMs)
            return viewport
        }
        nonmutating set { viewportState = newValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ChannelPicker(selected: $channels)
                Spacer(minLength: 8)
                if let resetConnection {
                    ChartTool(title: String(localized: "重置连接曲线和统计"), symbol: "arrow.clockwise", on: false) {
                        confirmingReset = true
                    }
                    .alert("重置连接曲线？", isPresented: $confirmingReset) {
                        Button("取消", role: .cancel) {}
                        Button("重置", role: .destructive, action: resetConnection)
                    } message: {
                        Text("将清空本次连接的曲线、最大值、平均值和瞬时峰值。正在录制的数据和上次记录均会保留。")
                    }
                }
                if source.followsLatest {
                    ChartTool(title: String(localized: "跟随最新"), symbol: "arrow.right.to.line", on: viewport.mode == .latest) {
                        marker = nil
                        viewport.toggleFollow(dataEndMs: dataEndMs)
                    }
                }
                ChartTool(title: String(localized: "显示全部（双击图表）"), symbol: "arrow.left.and.right",
                          on: viewport.mode == .entireRecording) {
                    showEntireRecording()
                }
            }
            GeometryReader { geo in
                ZStack {
                    Canvas(rendersAsynchronously: false) { ctx, size in
                        if isVisible { draw(ctx, size: size) }
                    }
                    ChartInteraction(onScroll: scrolled, onMagnify: magnified, onPan: panned, onSelect: selected,
                                     onHover: { hoverX = $0?.x }, onDoubleClick: showEntireRecording,
                                     onClick: { selection = nil; marker = nil })
                }
                .onAppear { size = geo.size }
                .onChange(of: geo.size) { _, s in size = s }
            }
            .help("拖动平移，滚轮或捏合缩放，按住 ⇧ 拖动选择区间，双击显示全部")
            .background(.background, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.panel).strokeBorder(.separator, lineWidth: 0.5))
            if let marker {
                HStack(spacing: 8) {
                    Image(systemName: marker.isPeak ? "bolt.fill" : "circle.fill")
                        .foregroundStyle(marker.channel.color)
                    Text(marker.isPeak ? "瞬时峰值" : "曲线最大值")
                    Text(marker.channel.label)
                    Text(marker.channel.format(marker.value)).fontWeight(.semibold)
                    Text(timeLabel(marker.timeMs)).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button { self.marker = nil } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清除标记")
                }
                .font(.caption.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 8)
                .frame(height: Theme.controlHeight)
                .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: Theme.Radius.chip))
            }
            if let stats = selectionStats {
                SelectionStatsView(stats: stats, channels: channels)
            }
        }
        .onChange(of: focus, initial: true) { _, target in
            guard let target else { marker = nil; return }
            if !channels.contains(target.channel) { channels.append(target.channel) }
            marker = target
            hoverX = nil
            selection = nil
            viewport.focus(at: Double(target.timeMs), intervalMs: target.intervalMs, dataEndMs: dataEndMs)
        }
        .onChange(of: channels) { _, current in
            if let marker, !current.contains(marker.channel) { self.marker = nil }
        }
    }

    private func timeLabel(_ ms: Int64) -> String {
        startDate.map { TimeText.wallClock($0.addingTimeInterval(Double(ms) / 1000)) }
            ?? TimeText.elapsed(milliseconds: ms)
    }

    private var plotWidth: Double { max(Double(size.width - Self.insets.leading - Self.insets.trailing), 1) }

    // MARK: Input

    private func showEntireRecording() {
        marker = nil
        viewport.fit(dataEndMs: dataEndMs)
        selection = nil
    }

    private func plotX(_ p: CGPoint) -> Double { Double(p.x - Self.insets.leading) }

    private func scrolled(_ dx: CGFloat, _ dy: CGFloat, _ precise: Bool, _ zoomModifier: Bool, _ at: CGPoint) {
        if precise && !zoomModifier {
            // Trackpad: horizontal swipe pans, vertical swipe zooms.
            if abs(dx) > abs(dy) {
                viewport.pan(byPixels: -dx, width: plotWidth, dataEndMs: dataEndMs)
            } else {
                viewport.zoom(by: exp(Double(dy) * 0.01), anchorX: plotX(at), width: plotWidth, dataEndMs: dataEndMs)
            }
        } else {
            // Mouse wheel zooms; shift (horizontal wheel) pans.
            if dx != 0 && dy == 0 {
                viewport.pan(byPixels: -dx * 10, width: plotWidth, dataEndMs: dataEndMs)
            } else {
                viewport.zoom(by: exp(Double(dy) * (precise ? 0.01 : 0.1)), anchorX: plotX(at), width: plotWidth, dataEndMs: dataEndMs)
            }
        }
    }

    private func magnified(_ factor: CGFloat, _ at: CGPoint) {
        viewport.zoom(by: Double(factor), anchorX: plotX(at), width: plotWidth, dataEndMs: dataEndMs)
    }

    private func panned(_ phase: ChartInteraction.Drag, _ dx: CGFloat) {
        if phase == .changed { viewport.pan(byPixels: Double(dx), width: plotWidth, dataEndMs: dataEndMs) }
    }

    private func selected(_ phase: ChartInteraction.Drag, _ at: CGPoint) {
        let ms = min(max(viewport.ms(forX: plotX(at), width: plotWidth), 0), dataEndMs)
        switch phase {
        case .began: selectionAnchor = ms; selection = nil
        case .changed, .ended:
            guard let a = selectionAnchor else { return }
            selection = (min(a, ms), max(a, ms))
            if phase == .ended && (selection!.end - selection!.start) / viewport.spanMs * plotWidth < 3 { selection = nil }
        }
    }

    private var selectionStats: RangeStats? {
        guard let selection else { return nil }
        return source.withData(index: index, channels: channels) { data in
            let lo = data.index(atOrAfter: selection.start)
            let hi = data.index(atOrAfter: selection.end + 0.001)
            return RangeStats.compute(data, range: lo..<hi, channels: channels)
        } ?? nil
    }

    // MARK: Drawing

    private func draw(_ ctx: GraphicsContext, size: CGSize) {
        let plot = CGRect(x: Self.insets.leading, y: Self.insets.top,
                          width: max(size.width - Self.insets.leading - Self.insets.trailing, 1),
                          height: max(size.height - Self.insets.top - Self.insets.bottom, 1))
        let drawn = source.withData(index: index, channels: channels) { data -> Bool in
            let vp = viewport
            let visibleMarker = marker.flatMap { (vp.startMs...vp.endMs).contains(Double($0.timeMs)) ? $0 : nil }
            guard !channels.isEmpty, !data.isEmpty || visibleMarker != nil else { return false }
            let visible = data.indexRange(startMs: vp.startMs, endMs: vp.endMs)
            let buckets = Int(plot.width)
            let lanes = LanePlanner.layout(channels: channels, data: data, visible: visible, plot: plot, gap: 26,
                                           maxBuckets: buckets, marker: visibleMarker.map { ($0.channel, $0.value) })
            drawTimeAxis(ctx, plot: plot, viewport: vp)
            if let selection { drawSelection(ctx, plot: plot, viewport: vp, selection: selection) }
            for lane in lanes {
                drawLaneFrame(ctx, lane: lane)
                var clipped = ctx
                clipped.clip(to: Path(lane.frame.insetBy(dx: 0, dy: -1)))
                for c in lane.channels {
                    var path = Path()
                    for seg in Polyline.segments(c, data: data, visible: visible, viewport: vp, lane: lane, maxBuckets: buckets) {
                        path.addLines(seg)
                    }
                    clipped.stroke(path, with: .color(c.color), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                }
            }
            if let m = visibleMarker, let lane = lanes.first(where: { $0.channels.contains(m.channel) }) {
                let x = plot.minX + CGFloat(vp.x(forMs: Double(m.timeMs), width: plot.width))
                let y = lane.y(m.value)
                var line = Path()
                line.move(to: CGPoint(x: x, y: plot.minY))
                line.addLine(to: CGPoint(x: x, y: plot.maxY))
                ctx.stroke(line, with: .color(m.channel.color), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                let box = CGRect(x: x - 5, y: y - 5, width: 10, height: 10)
                var symbol = Path(ellipseIn: box)
                if m.isPeak {
                    symbol = Path()
                    symbol.addLines([CGPoint(x: x, y: y - 6), CGPoint(x: x + 6, y: y),
                                     CGPoint(x: x, y: y + 6), CGPoint(x: x - 6, y: y)])
                    symbol.closeSubpath()
                }
                ctx.fill(symbol, with: .color(m.channel.color))
                ctx.stroke(symbol, with: .color(.white), lineWidth: 1.5)
            }
            if let hoverX { drawHover(ctx, data: data, lanes: lanes, plot: plot, viewport: vp, x: hoverX) }
            return true
        } ?? false
        if !drawn {
            ctx.draw(Text(channels.isEmpty ? String(localized: "选择要显示的通道") : String(localized: "没有测量数据")).foregroundStyle(.secondary),
                     at: CGPoint(x: size.width / 2, y: size.height / 2))
        }
    }

    private func drawTimeAxis(_ ctx: GraphicsContext, plot: CGRect, viewport vp: Viewport) {
        let ticks = Ticks.time(startMs: vp.startMs, endMs: vp.endMs, width: plot.width, startDate: startDate)
        for (index, tick) in ticks.enumerated() {
            let x = plot.minX + CGFloat(vp.x(forMs: tick.value, width: plot.width))
            var grid = Path(); grid.move(to: CGPoint(x: x, y: plot.minY)); grid.addLine(to: CGPoint(x: x, y: plot.maxY))
            ctx.stroke(grid, with: .color(.secondary.opacity(0.12)), lineWidth: 0.5)
            let label = ctx.resolve(Text(tick.label).font(.caption2.monospacedDigit()).foregroundStyle(.secondary))
            var labelX = x
            if index == ticks.count - 1 {
                let width = label.measure(in: CGSize(width: plot.width, height: Self.insets.bottom)).width
                labelX = min(x, plot.maxX + Self.insets.trailing - 4 - width / 2)
            }
            ctx.draw(label, at: CGPoint(x: labelX, y: plot.maxY + 4), anchor: .top)
        }
    }

    private func drawLaneFrame(_ ctx: GraphicsContext, lane: LaneLayout) {
        for tick in lane.ticks {
            let y = lane.y(Float(tick.value))
            var grid = Path(); grid.move(to: CGPoint(x: lane.frame.minX, y: y)); grid.addLine(to: CGPoint(x: lane.frame.maxX, y: y))
            ctx.stroke(grid, with: .color(.secondary.opacity(0.15)), lineWidth: 0.5)
            ctx.draw(Text(tick.label).font(.caption2).monospacedDigit().foregroundStyle(.secondary),
                     at: CGPoint(x: lane.frame.minX - 4, y: y), anchor: .trailing)
        }
        let first = lane.channels.first
        let title = Text("\(lane.lane.title)").font(.caption.weight(.semibold)).foregroundColor(first?.color ?? .secondary)
            + Text("  \(lane.lane.unit)").font(.caption).foregroundColor(.secondary)
        ctx.draw(title, at: CGPoint(x: lane.frame.minX + 6, y: lane.frame.minY + 3), anchor: .topLeading)
        var base = Path(); base.move(to: CGPoint(x: lane.frame.minX, y: lane.frame.maxY)); base.addLine(to: CGPoint(x: lane.frame.maxX, y: lane.frame.maxY))
        ctx.stroke(base, with: .color(.secondary.opacity(0.35)), lineWidth: 0.5)
    }

    private func drawSelection(_ ctx: GraphicsContext, plot: CGRect, viewport vp: Viewport, selection: (start: Double, end: Double)) {
        let x0 = plot.minX + CGFloat(vp.x(forMs: selection.start, width: plot.width))
        let x1 = plot.minX + CGFloat(vp.x(forMs: selection.end, width: plot.width))
        let band = CGRect(x: x0, y: plot.minY, width: max(x1 - x0, 1), height: plot.height)
        ctx.fill(Path(band), with: .color(.accentColor.opacity(0.12)))
        for x in [band.minX, band.maxX] {
            var edge = Path(); edge.move(to: CGPoint(x: x, y: plot.minY)); edge.addLine(to: CGPoint(x: x, y: plot.maxY))
            ctx.stroke(edge, with: .color(.accentColor.opacity(0.6)), lineWidth: 1)
        }
    }

    private func drawHover(_ ctx: GraphicsContext, data: ChartData, lanes: [LaneLayout], plot: CGRect, viewport vp: Viewport, x: CGFloat) {
        guard x >= plot.minX, x <= plot.maxX,
              let i = data.nearestIndex(to: vp.ms(forX: Double(x - plot.minX), width: plot.width)) else { return }
        let px = plot.minX + CGFloat(vp.x(forMs: Double(data.timeMs(i)), width: plot.width))
        var line = Path(); line.move(to: CGPoint(x: px, y: plot.minY)); line.addLine(to: CGPoint(x: px, y: plot.maxY))
        ctx.stroke(line, with: .color(.primary.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        for lane in lanes {
            for c in lane.channels {
                let v = data.value(c, at: i)
                guard !v.isNaN else { continue }
                let dot = CGRect(x: px - 3.5, y: lane.y(v) - 3.5, width: 7, height: 7)
                ctx.fill(Path(ellipseIn: dot.insetBy(dx: -1.5, dy: -1.5)), with: .color(Color(nsColor: .textBackgroundColor)))
                ctx.fill(Path(ellipseIn: dot), with: .color(c.color))
            }
        }
        let ms = data.timeMs(i)
        let time = timeLabel(ms)
        // Tooltip: time on top, then one row per channel with the value right-aligned.
        let width: CGFloat = 168, rowH: CGFloat = 16
        let tipX = px + 12 + width > plot.maxX ? px - 12 - width : px + 12
        let box = CGRect(x: tipX, y: plot.minY + 6, width: width, height: CGFloat(channels.count + 1) * rowH + 12)
        ctx.drawLayer { layer in
            layer.addFilter(.shadow(color: .black.opacity(0.18), radius: 6, y: 2))
            layer.fill(Path(roundedRect: box, cornerRadius: Theme.Radius.panel), with: .color(Color(nsColor: .windowBackgroundColor)))
        }
        ctx.stroke(Path(roundedRect: box, cornerRadius: Theme.Radius.panel), with: .color(.secondary.opacity(0.25)), lineWidth: 0.5)
        var y = box.minY + 6
        ctx.draw(Text(time).font(.caption.monospacedDigit().weight(.semibold)), at: CGPoint(x: box.minX + 10, y: y), anchor: .topLeading)
        y += rowH
        for c in channels {
            ctx.fill(Path(roundedRect: CGRect(x: box.minX + 10, y: y + 6, width: 8, height: 3), cornerRadius: 1.5), with: .color(c.color))
            ctx.draw(Text(c.label).font(.caption).foregroundStyle(.secondary), at: CGPoint(x: box.minX + 24, y: y), anchor: .topLeading)
            ctx.draw(Text(c.format(data.value(c, at: i))).font(.caption.monospacedDigit()),
                     at: CGPoint(x: box.maxX - 10, y: y), anchor: .topTrailing)
            y += rowH
        }
    }
}

private struct SelectionStatsView: View {
    let stats: RangeStats
    let channels: [Channel]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 16) {
                Text("选区 \(TimeText.elapsed(milliseconds: stats.startMs)) – \(TimeText.elapsed(milliseconds: stats.endMs))")
                Text("时长 \(String(format: "%.3f s", Double(stats.durationMs) / 1000))")
                Text("\(stats.pointCount) 点")
                Text("Δ电量 \(String(format: "%.4f", stats.charge)) Ah")
                Text("Δ能量 \(String(format: "%.4f", stats.energy)) Wh")
            }
            .font(.caption.weight(.semibold))
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 2) {
                GridRow {
                    Text("通道")
                    Text("最小").gridColumnAlignment(.trailing)
                    Text("最大").gridColumnAlignment(.trailing)
                    Text("平均").gridColumnAlignment(.trailing)
                }
                .foregroundStyle(.secondary)
                ForEach(channels.filter { stats.values[$0] != nil }, id: \.self) { c in
                    let v = stats.values[c]!
                    GridRow {
                        Text(c.label).foregroundStyle(c.color)
                        Text(c.format(v.min)); Text(c.format(v.max)); Text(c.format(v.mean))
                    }
                }
            }
            .font(.caption.monospacedDigit())
        }
        .padding(10)
        .background(.fill.quinary, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
        .textSelection(.enabled)
    }
}
