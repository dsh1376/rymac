import SwiftUI
import UniformTypeIdentifiers
import RykenCapture
import RykenChart
import RykenData
import RykenProtocol

/// One tester, laid out like a bench instrument: readout column on the left,
/// full-height chart on the right, record and page controls in the toolbar.
struct DeviceView: View {
    enum Page: String, CaseIterable {
        case data, pd, ufcs
        var title: String {
            switch self {
            case .data: String(localized: "实时")
            case .pd: "PD"
            case .ufcs: "UFCS"
            }
        }
    }

    let model: DeviceModel
    let manager: DeviceManager
    @State private var page = Page.data

    var body: some View {
        // The window's minimum size comes from this fixed frame only. Content
        // in the overlay does not take part in that measurement, so readout
        // and chart updates do not re-measure the whole tree for the window.
        // Toolbar items stay attached to one view as the page content changes.
        Color.clear
            .frame(minWidth: 760, minHeight: 520)
            .overlay { content }
        .navigationTitle(model.title)
        .navigationSubtitle(subtitle)
        .toolbar {
            if model.isOnline {
                ToolbarItem(placement: .principal) {
                    PageSwitcher(page: $page)
                }
                // Same controls on every page, so nothing jumps when switching
                // and a running recording stays visible from the protocol pages.
                ToolbarItemGroup(placement: .primaryAction) {
                    RecordSettingsButton(model: model)
                    // The toolbar group is 36 pt tall and the capsule 26 pt:
                    // 5 pt at the end matches the 5 pt above and below.
                    RecordButton(model: model).padding(.trailing, 5)
                }
            }
            ToolbarItem(placement: .primaryAction) { DeviceMenu(model: model, manager: manager) }
        }
    }

    /// Page content. Readout and chart stay in the tree across protocol pages.
    private var content: some View {
        ZStack {
            if model.presentation.hasReading, model.isOnline {
                // Keep the chart's hosting views and viewport across protocol
                // pages. Recreating them on return delays the first frame.
                HStack(spacing: 0) {
                    ReadoutColumn(model: model)
                        .id(model.connectionTraceID)
                        .frame(width: Theme.readoutWidth)
                    Divider()
                    DeviceChart(model: model, isVisible: page == .data)
                        .padding(.horizontal, 16).padding(.vertical, 12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .opacity(page == .data ? 1 : 0)
                .allowsHitTesting(page == .data)
                .accessibilityHidden(page != .data)

                switch page {
                case .data: EmptyView()
                case .pd:
                    ProtocolPanel(model: model, kind: .pd)
                case .ufcs:
                    ProtocolPanel(model: model, kind: .ufcs)
                }
            } else {
                PhaseMessage(model: model)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        // The inset overlaps its children: stack the rows explicitly.
                        VStack(spacing: 0) {
                            if let recording = model.lastRecording {
                                OfflineExportRow(title: String(localized: "上次记录"), details: String(localized: "\(recording.count.formatted()) 点"),
                                                 document: RykenDocument(.recording(recording)))
                            }
                            if let last = model.lastProtocolLog, !last.log.messages.isEmpty {
                                OfflineExportRow(title: last.log.kind == .pd ? String(localized: "上次 PD 抓包") : String(localized: "上次 UFCS 抓包"),
                                                 details: String(localized: "\(last.log.messages.count.formatted()) 条报文"),
                                                 document: RykenDocument(.protocolLog(last.log, framesRead: last.framesRead,
                                                                                      elapsedMs: last.elapsedMs)))
                            }
                        }
                    }
            }
        }
    }

    private var subtitle: String {
        let state = StatusDot.describe(model).0
        guard let id = model.identity ?? model.lastIdentity else { return state }
        return String(localized: "\(state) · 硬件 \(id.hardwareVersion) · 固件 \(id.firmwareVersion)")
    }
}

// MARK: Toolbar

/// Connect / disconnect and window actions.
private struct DeviceMenu: View {
    let model: DeviceModel
    let manager: DeviceManager
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Menu {
            switch model.phase {
            case .online: Button("断开连接") { Task { await model.disconnect() } }
            case .idle, .failed: Button("连接") { Task { await model.connect() } }
            case .removed: Button("移除") { manager.forget(model) }
            case .connecting: EmptyView()
            }
            Button("在新窗口中打开") { openWindow(id: "device", value: model.id) }
            Divider()
            Button("设备工具…") { openWindow(id: "tools", value: model.id) }
            Button("机身外观…") { openWindow(id: "appearance") }
            Button("固件更新…") { openWindow(id: "firmware") }
            Divider()
            Text("USB 序列号 \(model.info.usbSerial)")
        } label: {
            Label("设备", systemImage: "ellipsis.circle")
        }
        .help("设备操作")
    }
}

/// Page switch in the toolbar. Not a segmented Picker: on macOS 26 its
/// selection pill stretches while it moves, and a content-sized control
/// changes width because the selected label is bolder. Here every segment
/// has the same fixed width and the pill keeps its shape while it slides.
private struct PageSwitcher: View {
    @Binding var page: DeviceView.Page
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection
    private let segmentWidth: CGFloat = 58

    var body: some View {
        let pages = DeviceView.Page.allCases
        let selection = pages.firstIndex(of: page) ?? 0
        let direction: CGFloat = layoutDirection == .leftToRight ? 1 : -1
        HStack(spacing: 0) {
            ForEach(Array(pages.enumerated()), id: \.element) { i, p in
                Button { page = p } label: {
                    Text(p.title)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(page == p ? .primary : .secondary)
                        .frame(width: segmentWidth, height: 26)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
                .accessibilityAddTraits(page == p ? .isSelected : [])
                .help(String(localized: "\(p.title)（⌘\(i + 1)）"))
            }
        }
        // The selection moves independently of the content window's update.
        .background(alignment: .leading) {
            Capsule().fill(.fill.secondary)
                .frame(width: segmentWidth, height: 26)
                .offset(x: CGFloat(selection) * segmentWidth * direction)
                .animation(reduceMotion ? nil : Motion.slide, value: selection)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .padding(3)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("页面")
    }
}

/// Start/stop recording. Idle: outlined with a red dot. Recording: solid red
/// with the elapsed time, so the state reads from across the desk.
struct RecordButton: View {
    let model: DeviceModel
    @AppStorage("samplingRate") private var rate = SamplingRate.sps10.rawValue
    @AppStorage("wallClockTime") private var wallClock = false
    @AppStorage("autoStopEnabled") private var autoStopEnabled = false
    @AppStorage("autoStopQuantity") private var autoStopQuantity = AutoStop.Quantity.power.rawValue
    @AppStorage("autoStopThreshold") private var autoStopThreshold = 3.0
    @AppStorage("autoStopSeconds") private var autoStopSeconds = 10

    var body: some View {
        if let seconds = model.presentation.recordingSeconds {
            Button { model.stopRecording() } label: {
                HStack(spacing: 7) {
                    RoundedRectangle(cornerRadius: 2).fill(.white).frame(width: 9, height: 9)
                    Text(Fmt.clock(seconds: seconds)).monospacedDigit()
                }
                .font(.callout.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12).frame(minWidth: 76).frame(height: 26)
                .background(Theme.record, in: Capsule())
            }
            .buttonStyle(PressableStyle())
            .keyboardShortcut(".", modifiers: .command)
            .help("停止记录 (⌘.)")
            .accessibilityLabel("停止记录")
        } else {
            Button { start() } label: {
                HStack(spacing: 7) {
                    Circle().fill(Theme.record).frame(width: 9, height: 9)
                    Text("记录")
                }
                .font(.callout.weight(.semibold))
                .padding(.horizontal, 12).frame(minWidth: 76).frame(height: 26)
                .background(.fill.tertiary, in: Capsule())
            }
            .buttonStyle(PressableStyle())
            .keyboardShortcut("r", modifiers: .command)
            .help("开始记录 (⌘R)")
        }
    }

    private func start() {
        let autoStop = autoStopEnabled
            ? AutoStop(quantity: AutoStop.Quantity(rawValue: autoStopQuantity) ?? .power,
                       threshold: Float(autoStopThreshold), seconds: max(autoStopSeconds, 1))
            : nil
        model.startRecording(rate: SamplingRate(rawValue: rate) ?? .sps10, autoStop: autoStop, wallClock: wallClock)
    }
}

/// Sampling and auto-stop settings, out of the way in a popover.
private struct RecordSettingsButton: View {
    let model: DeviceModel
    @State private var shown = false

    var body: some View {
        Button { shown.toggle() } label: {
            Label("记录设置", systemImage: "slider.horizontal.3")
        }
        .help("记录设置")
        .popover(isPresented: $shown, arrowEdge: .bottom) {
            RecordSettings().disabled(model.isRecording)
        }
    }
}

private struct RecordSettings: View {
    @AppStorage("samplingRate") private var rate = SamplingRate.sps10.rawValue
    @AppStorage("wallClockTime") private var wallClock = false
    @AppStorage("autoStopEnabled") private var autoStopEnabled = false
    @AppStorage("autoStopQuantity") private var autoStopQuantity = AutoStop.Quantity.power.rawValue
    @AppStorage("autoStopThreshold") private var autoStopThreshold = 3.0
    @AppStorage("autoStopSeconds") private var autoStopSeconds = 10

    var body: some View {
        Form {
            Section {
                Picker("采样率", selection: $rate) {
                    ForEach(SamplingRate.allCases) { Text($0.label).tag($0.rawValue) }
                }
                Toggle("时间轴显示系统时间", isOn: $wallClock)
            }
            Section {
                Toggle("自动停止", isOn: $autoStopEnabled)
                Group {
                    Picker("条件", selection: $autoStopQuantity) {
                        Text("功率低于").tag(AutoStop.Quantity.power.rawValue)
                        Text("电流低于").tag(AutoStop.Quantity.current.rawValue)
                    }
                    LabeledContent("阈值") {
                        HStack(spacing: 4) {
                            TextField("阈值", value: $autoStopThreshold, format: .number)
                                .labelsHidden().multilineTextAlignment(.trailing).frame(width: 64)
                            Text(autoStopQuantity == AutoStop.Quantity.power.rawValue ? "W" : "A").foregroundStyle(.secondary)
                        }
                    }
                    LabeledContent("持续") {
                        HStack(spacing: 4) {
                            TextField("秒", value: $autoStopSeconds, format: .number)
                                .labelsHidden().multilineTextAlignment(.trailing).frame(width: 64)
                            Text("秒").foregroundStyle(.secondary)
                        }
                    }
                }
                .disabled(!autoStopEnabled)
            } footer: {
                Text("记录进行中不能修改。").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 300)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: Readouts

/// How the voltage, current and power readouts are drawn.
enum ReadoutStyle: String, CaseIterable, Identifiable {
    /// Thin numerals keyed to the chart colors.
    case standard
    /// Large numerals on colored tiles.
    case meter
    var id: String { rawValue }
    var label: String {
        switch self {
        case .standard: String(localized: "标准")
        case .meter: String(localized: "仪表屏")
        }
    }

    static func selection(for stored: Binding<String>) -> Binding<Self> {
        Binding(get: {
            let value = stored.wrappedValue
            return value == "statistics" ? .meter : Self(rawValue: value) ?? .standard
        }, set: { stored.wrappedValue = $0.rawValue })
    }
}

private struct ReadoutColumn: View {
    let model: DeviceModel
    @State private var slow: SlowReading?
    @AppStorage("readoutStyle") private var style = ReadoutStyle.standard.rawValue

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                readouts(compact: geometry.size.height < 580)
                    .frame(width: geometry.size.width)
                    .frame(minHeight: geometry.size.height, alignment: .top)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(.fill.quinary)
        .task(id: model.recordingID) {
            let s = SlowReading(model)
            slow = s
            await s.follow(model)
        }
    }

    private func readouts(compact: Bool) -> some View {
        let snapshot = slow?.snapshot ?? model.snapshot
        let reading = snapshot.latest
            ?? Reading(voltage: 0, current: 0, dPlus: 0, dMinus: 0, cc1: 0, cc2: 0, temperature: nil, phoneBattery: 0)
        let readoutStyle = ReadoutStyle.selection(for: $style)
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: compact ? 5 : 10) {
                if readoutStyle.wrappedValue == .meter {
                    MeterScreen(reading: reading)
                } else {
                    PrimaryReadout(channel: .voltage, value: reading.voltage, unit: "V")
                    PrimaryReadout(channel: .current, value: reading.current, unit: "A")
                    PrimaryReadout(channel: .power, value: reading.power, unit: "W")
                }
                MeterSummary(model: model, snapshot: snapshot)
            }
            .contextMenu {
                Picker("读数样式", selection: readoutStyle) {
                    ForEach(ReadoutStyle.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
            }
            .padding(.bottom, compact ? 6 : 10)

            Divider().padding(.bottom, compact ? 6 : 10)

            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: compact ? 3 : 6) {
                SecondaryRow("D+", Fmt.millivoltsAsVolts(reading.dPlus), "D−", Fmt.millivoltsAsVolts(reading.dMinus))
                SecondaryRow("CC1", Fmt.millivoltsAsVolts(reading.cc1), "CC2", Fmt.millivoltsAsVolts(reading.cc2))
                SecondaryRow("温度", Fmt.temperature(reading.temperature), "电量", String(format: "%.0f %%", reading.phoneBattery))
            }
            .font(.callout)

            Spacer(minLength: compact ? 6 : 12)

            SessionBlock(model: model, snapshot: snapshot)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, compact ? 8 : 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Three decimals below 100, two from 100 up.
private func readoutText(_ value: Float) -> String {
    String(format: value >= 100 ? "%.2f" : "%.3f", value)
}

/// Large thin numeral with its unit; the dot ties it to the chart line.
private struct PrimaryReadout: View {
    let channel: Channel
    let value: Float
    let unit: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Circle().fill(channel.color).frame(width: 7, height: 7)
                Text(channel.label).font(.subheadline).foregroundStyle(.secondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(readoutText(value))
                    .font(.system(size: 40, weight: .light))
                    .monospacedDigit()
                    .tracking(-0.8)
                Text(unit).font(.title3).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Large readouts inspired by the tester's color display.
private struct MeterScreen: View {
    let reading: Reading

    var body: some View {
        VStack(spacing: 5) {
            MeterTile(label: String(localized: "电压"), value: reading.voltage, unit: "V",
                      color: Color(red: 0.36, green: 0.82, blue: 0.60))
            MeterTile(label: String(localized: "电流"), value: reading.current, unit: "A",
                      color: Color(red: 0.13, green: 0.44, blue: 0.91))
            MeterTile(label: String(localized: "功率"), value: reading.power, unit: "W",
                      color: Color(red: 0.94, green: 0.27, blue: 0.29))
        }
        .padding(6)
        .background(.black, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct MeterTile: View {
    let label: String
    let value: Float
    let unit: String
    let color: Color

    var body: some View {
        HStack(alignment: .lastTextBaseline, spacing: 3) {
            Text(readoutText(value))
                .font(.system(size: 40, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(unit)
                .font(.system(size: 13, weight: .bold, design: .rounded))
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.horizontal, 10)
        .frame(height: 58)
        .background(color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(Text("\(readoutText(value)) \(unit)"))
    }
}

/// Compact comparison below the primary readouts.
private struct MeterSummary: View {
    let model: DeviceModel
    let snapshot: CaptureEngine.Snapshot
    @State private var showingPeaks = false

    private var stats: CaptureEngine.Statistics? {
        if model.scope == .connection { return snapshot.connectionStats }
        return model.isRecording ? snapshot.recording?.stats : model.finished?.stats
    }

    private var recordingLabel: LocalizedStringKey {
        model.isRecording || model.finished == nil ? "本次录制" : "上次记录"
    }

    var body: some View {
        let averages = stats?.averages
        let maximums = stats?.maximums
        let reading = snapshot.latest
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                HStack(spacing: 0) {
                    scopeButton(.connection, label: "本次连接")
                    scopeButton(.recording, label: recordingLabel)
                        .disabled(!model.isRecording && model.finished == nil)
                }
                .padding(2)
                .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 6))
                .accessibilityElement(children: .contain)
                .accessibilityLabel("统计范围")
                Button { showingPeaks.toggle() } label: {
                    Image(systemName: "waveform.path")
                        .font(.callout.weight(.medium))
                        .frame(width: 24, height: 24)
                        .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("查看并定位瞬时峰值")
                .accessibilityLabel("瞬时峰值")
                .disabled(stats?.peaks == nil)
                .popover(isPresented: $showingPeaks, arrowEdge: .trailing) {
                    if let peaks = stats?.peaks {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("瞬时峰值").font(.headline)
                                Spacer()
                                Text(model.scope == .connection ? "本次连接" : recordingLabel)
                                    .foregroundStyle(.secondary)
                            }
                            peakRow(.voltage, peaks.voltage)
                            Divider()
                            peakRow(.current, peaks.current)
                            Divider()
                            peakRow(.power, peaks.power)
                        }
                        .frame(width: 280)
                        .padding()
                    }
                }
            }
            HStack(spacing: 4) {
                column("MAX", label: "最大", color: Color(red: 0.65, green: 0.23, blue: 0.27)) {
                    maximum(.voltage, maximums?.voltage, stats?.peaks?.voltage)
                    Divider().padding(.horizontal, 5)
                    maximum(.current, maximums?.current, stats?.peaks?.current)
                    Divider().padding(.horizontal, 5)
                    maximum(.power, maximums?.power, stats?.peaks?.power)
                }
                column("AVG", label: "平均", color: Color(red: 0.06, green: 0.41, blue: 0.43)) {
                    values(averages?.voltage, averages?.current, averages?.power)
                }
                .help("按测量帧的时间间隔加权平均")
                column("NOW", label: "实时", color: Color(red: 0.18, green: 0.34, blue: 0.69)) {
                    values(reading?.voltage, reading?.current, reading?.power)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(model.scope == .connection ? "本次连接" : recordingLabel)
        }
    }

    private func scopeButton(_ scope: DeviceModel.Scope, label: LocalizedStringKey) -> some View {
        let selected = model.scope == scope
        return Button { model.scope = scope } label: {
            Text(label)
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(selected ? Color.white : .primary)
                .padding(.horizontal, 3)
                .frame(maxWidth: .infinity, minHeight: 20)
                .background(selected ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: Theme.Radius.chip))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func peakRow(_ channel: Channel, _ peak: CaptureEngine.Peak) -> some View {
        let frame = peak.reading
        let value = channel == .voltage ? frame.voltage : channel == .current ? frame.current : frame.power
        return Button {
            showingPeaks = false
            locate(channel, value: value, timeMs: peak.timeMs, isPeak: true)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(channel.label).foregroundStyle(channel.color)
                    Text(channel.format(value)).fontWeight(.semibold)
                    Spacer()
                    Text(Fmt.elapsed(peak.timeMs)).font(.caption)
                    Image(systemName: "scope").foregroundStyle(Color.accentColor)
                }
                Text(verbatim: "\(Fmt.volts(frame.voltage))   \(Fmt.amps(frame.current))   \(Fmt.watts(frame.power))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .monospacedDigit()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("在图表中定位")
    }

    private func locate(_ channel: Channel, value: Float, timeMs: Int64, isPeak: Bool) {
        guard let stats else { return }
        model.chartFocus = ChartMarker(channel: channel, value: value, timeMs: timeMs,
                                       intervalMs: stats.intervalMs, isPeak: isPeak)
    }

    @ViewBuilder
    private func maximum(_ channel: Channel, _ point: CaptureEngine.Maximum?, _ peak: CaptureEngine.Peak?) -> some View {
        if let point, let peak, let stats {
            let r = peak.reading
            let sample = channel == .voltage ? r.voltage : channel == .current ? r.current : r.power
            let curve = String(localized: "曲线最大值")
            let raw = String(localized: "瞬时峰值")
            let action = String(localized: "在图表中定位")
            Button { locate(channel, value: point.value, timeMs: point.timeMs, isPeak: false) } label: {
                value(point.value, channel: channel, unit: channel.unit).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(Text(verbatim: """
            \(curve)   \(channel.format(point.value))   ·   \(stats.intervalMs) ms
            \(Fmt.elapsed(point.timeMs))

            \(raw)   \(channel.format(sample))
            \(Fmt.elapsed(peak.timeMs))   ·   \(Fmt.volts(r.voltage))   \(Fmt.amps(r.current))

            \(action)
            """))
        } else {
            value(nil, channel: channel, unit: channel.unit)
        }
    }

    @ViewBuilder
    private func values(_ voltage: Float?, _ current: Float?, _ power: Float?) -> some View {
        value(voltage, channel: .voltage, unit: "V")
        Divider().padding(.horizontal, 5)
        value(current, channel: .current, unit: "A")
        Divider().padding(.horizontal, 5)
        value(power, channel: .power, unit: "W")
    }

    private func column(_ title: String, label: LocalizedStringKey, color: Color,
                        @ViewBuilder content: () -> some View) -> some View {
        VStack(spacing: 2) {
            Text(verbatim: title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 2)
                .background(color, in: RoundedRectangle(cornerRadius: Theme.Radius.chip))
                .accessibilityHidden(true)
            content()
        }
        .padding(2)
        .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: Theme.Radius.panel))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    private func value(_ value: Float?, channel: Channel, unit: String) -> some View {
        let number = value.map(readoutText) ?? "–"
        return HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(number)
                .font(.caption.monospacedDigit().weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(unit)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 10, alignment: .trailing)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.horizontal, 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(channel.label)
        .accessibilityValue(Text("\(number) \(unit)"))
    }
}

private struct SecondaryRow: View {
    let l1: LocalizedStringKey, v1: String, l2: LocalizedStringKey, v2: String
    init(_ l1: LocalizedStringKey, _ v1: String, _ l2: LocalizedStringKey, _ v2: String) { (self.l1, self.v1, self.l2, self.v2) = (l1, v1, l2, v2) }

    var body: some View {
        GridRow {
            Text(l1).foregroundStyle(.secondary)
            Text(v1).monospacedDigit().gridColumnAlignment(.trailing)
            Text(l2).foregroundStyle(.secondary).padding(.leading, 8)
            Text(v2).monospacedDigit().gridColumnAlignment(.trailing)
        }
    }
}

/// Bottom of the readout column: the recording in progress, the last one
/// with its export, or a hint.
private struct SessionBlock: View {
    let model: DeviceModel
    let snapshot: CaptureEngine.Snapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let s = snapshot.recording {
                HStack(spacing: 6) {
                    RecordDot(size: 7)
                    Text("记录中").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.record)
                    Spacer()
                    Text("\(snapshot.framesPerSecond) 帧/秒").font(.caption).foregroundStyle(.secondary)
                }
                facts(points: s.pointCount, ms: s.elapsedMs, charge: s.charge, energy: s.energy)
            } else if let last = model.lastRecording {
                HStack {
                    Text("上次记录").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    ExportButton(document: RykenDocument(.recording(last))).controlSize(.small)
                }
                let end = last.isEmpty ? nil : last[last.count - 1]
                facts(points: last.count, ms: last.elapsedMs, charge: end?.charge ?? 0, energy: end?.energy ?? 0)
            }
            if let error = model.commandError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private func facts(points: Int, ms: Int64, charge: Float, energy: Float) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
            GridRow {
                Text("时长").foregroundStyle(.secondary)
                Text(Fmt.elapsed(ms)).gridColumnAlignment(.trailing)
            }
            GridRow {
                Text("点数").foregroundStyle(.secondary)
                Text("\(points)")
            }
            GridRow {
                Text("电量").foregroundStyle(.secondary)
                Text(Fmt.ampHours(charge))
            }
            GridRow {
                Text("能量").foregroundStyle(.secondary)
                Text(Fmt.wattHours(energy))
                BatteryCapacityButton(energy: energy)
            }
        }
        .font(.callout.monospacedDigit())
    }
}

private struct PhaseMessage: View {
    let model: DeviceModel

    var body: some View {
        switch model.phase {
        case .failed(let message):
            ContentUnavailableView {
                Label("无法连接", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("重试") { Task { await model.connect() } }
            }
        case .online:
            ProgressView()
        case .connecting:
            ProgressView("正在握手…")
        case .removed:
            ContentUnavailableView("设备已拔出", systemImage: "cable.connector.slash",
                                   description: Text("重新插入后会自动连接。"))
        default:
            ContentUnavailableView {
                Label("未连接", systemImage: "cable.connector")
            } actions: {
                Button("连接") { Task { await model.connect() } }.buttonStyle(.borderedProminent)
            }
        }
    }
}

private struct OfflineExportRow: View {
    let title: String
    let details: String
    let document: RykenDocument

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8) {
                Text(title).fontWeight(.semibold)
                Text(details).foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                ExportButton(document: document)
            }
            .font(.callout)
            .padding(.horizontal, 16).padding(.vertical, 8)
        }
    }
}

// MARK: Chart

/// The selected trace shares its time origin and points with MAX.
private struct DeviceChart: View {
    let model: DeviceModel
    let isVisible: Bool
    @AppStorage("chartChannels") private var stored = "voltage,current,power"
    @AppStorage("wallClockTime") private var wallClock = false

    private var channels: Binding<[Channel]> {
        Binding(get: { stored.split(separator: ",").compactMap { Channel(rawValue: String($0)) } },
                set: { stored = $0.map(\.rawValue).joined(separator: ",") })
    }

    var body: some View {
        switch model.scope {
        case .connection:
            let update = model.chartUpdate
            ChartView(source: .live(model.engine), version: update?.pointCount ?? 0,
                      dataEndMs: Double(update?.lastPointMs ?? 0),
                      startDate: wallClock ? update?.startDate : nil, isVisible: isVisible,
                      focus: model.chartFocus, resetConnection: model.resetConnectionTrace, channels: channels)
                .id(model.connectionTraceID)
        case .recording:
            let active = model.recordingUpdate
            let finished = active == nil ? model.lastRecording : nil
            let date = finished?.timeStyle == .wallClock ? finished?.startDate : nil
            ChartView(source: .recording(model.engine, finished: finished),
                      version: active?.pointCount ?? finished?.count ?? 0,
                      dataEndMs: Double(active?.lastPointMs ?? finished?.time.last ?? 0),
                      startDate: active?.startDate ?? date, isVisible: isVisible,
                      focus: model.chartFocus, channels: channels)
                .id(model.recordingID)
        }
    }
}

// MARK: Protocol

/// PD or UFCS capture controls and table.
private struct ProtocolPanel: View {
    let model: DeviceModel
    let kind: ProtocolKind

    private var capturingThis: Bool { model.presentation.protocolKind == kind }
    private var name: String { kind == .pd ? "PD" : "UFCS" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                captureButton
                ProtocolBusReadout(model: model)
                if !capturingThis, model.isCapturingProtocol {
                    Text("开始后会停止正在进行的\(kind == .pd ? "UFCS" : "PD")抓包")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let error = model.commandError {
                    Label(error, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                }
                if !model.isCapturingProtocol, let last = model.lastProtocolLog, last.log.kind == kind, !last.log.messages.isEmpty {
                    ExportButton(document: RykenDocument(.protocolLog(last.log, framesRead: last.framesRead, elapsedMs: last.elapsedMs)))
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            Divider()
            if let rows = model.protocolRows, rows.kind == kind {
                ProtocolTable(kind: kind, rows: rows.rows, summary: rows.summary, follow: capturingThis)
            } else {
                ContentUnavailableView {
                    Label("没有\(name)报文", systemImage: "list.bullet.rectangle")
                } description: {
                    Text("接上\(name)充电器和用电设备后开始抓包")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder private var captureButton: some View {
        if capturingThis {
            Button { Task { await model.stopProtocol() } } label: {
                HStack(spacing: 7) {
                    RecordDot(size: 7, color: .white)
                    Text("停止抓包")
                }
                .font(.callout.weight(.semibold)).foregroundStyle(.white)
                .padding(.horizontal, 12).frame(height: Theme.controlHeight)
                .background(Theme.record, in: Capsule())
            }
            .buttonStyle(PressableStyle())
        } else {
            Button { Task { await model.startProtocol(kind) } } label: {
                Label("开始抓包", systemImage: "waveform.path.ecg")
                    .font(.callout.weight(.semibold))
                    .padding(.horizontal, 12).frame(height: Theme.controlHeight)
                    .background(.fill.tertiary, in: Capsule())
            }
            .buttonStyle(PressableStyle())
        }
    }
}

private struct ProtocolBusReadout: View {
    let model: DeviceModel
    @State private var slow: SlowReading?

    var body: some View {
        HStack(spacing: 10) {
            if let reading = slow?.snapshot.latest {
                BusValue(channel: .voltage, text: Fmt.volts(reading.voltage))
                BusValue(channel: .current, text: Fmt.amps(reading.current))
            }
        }
        .task(id: model.id) {
            let reading = SlowReading(model)
            slow = reading
            await reading.follow(model)
        }
    }
}

private struct BusValue: View {
    let channel: Channel
    let text: String
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(channel.color).frame(width: 6, height: 6)
            Text(text).monospacedDigit()
        }
        .font(.callout)
    }
}

/// "导出…" with the file types of the document's content.
struct ExportButton: View {
    let document: RykenDocument
    @State private var exporting = false
    @State private var type: UTType = .rykenRecording
    @State private var error: String?

    var body: some View {
        Menu {
            ForEach(document.exportTypes, id: \.identifier) { t in
                Button(t == .commaSeparatedText ? String(localized: "CSV 表格") : (t.localizedDescription ?? t.identifier)) {
                    type = t
                    exporting = true
                }
            }
        } label: {
            Label("导出…", systemImage: "square.and.arrow.up")
        }
        .fixedSize()
        .fileExporter(isPresented: $exporting, document: document, contentType: type,
                      defaultFilename: document.defaultFilename) { result in
            if case .failure(let e) = result { error = e.localizedDescription }
        }
        .alert("导出失败", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好") {}
        } message: { Text(error ?? "") }
    }
}
