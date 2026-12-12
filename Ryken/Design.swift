import SwiftUI
import RykenCapture
import RykenData

/// Design tokens. Bench-instrument direction: quiet system surfaces, large
/// thin tabular numerals keyed to chart colors, brand red only for recording.
enum Theme {
    /// RYKEN red. Means "recording" and nothing else.
    static let record = Color(red: 0.88, green: 0.17, blue: 0.20)

    enum Radius {
        /// Legend chips, small badges.
        static let chip: CGFloat = 4
        /// Plot well, tooltips, inline panels.
        static let panel: CGFloat = 8
    }

    /// Readout column width: fits "100.000" at the readout size plus its unit.
    static let readoutWidth: CGFloat = 236
    /// Height of in-content controls (chips, capture button, filter field,
    /// chart tools), so rows of mixed controls share one center line.
    static let controlHeight: CGFloat = 24
}

/// Snapshot of a tester for displays a person reads. The device streams 125
/// frames/s and the app polls at 25 Hz; digits changing that fast flicker and
/// cannot be read. Bench meters refresh their display at 2-5 Hz.
@MainActor
@Observable
final class SlowReading {
    static let interval: Duration = .milliseconds(200)
    private(set) var snapshot: CaptureEngine.Snapshot

    init(_ model: DeviceModel) { snapshot = model.snapshot }

    /// Copies the model's snapshot every `interval` until cancelled. Reading
    /// `model.snapshot` here, outside a view body, keeps the 25 Hz updates
    /// from re-rendering the views that use this object.
    func follow(_ model: DeviceModel) async {
        while !Task.isCancelled {
            snapshot = model.snapshot
            try? await Task.sleep(for: Self.interval)
        }
    }
}

enum Motion {
    /// Press acknowledgement. Under 160 ms so a click never reads as lag.
    static let press = Animation.easeOut(duration: 0.12)
    /// Ease in and out so the page pill visibly travels between segments.
    static let slide = Animation.easeInOut(duration: 0.24)
    /// REC dot breathing. Slow enough to read as "alive", not as an alarm.
    static let recordPulse = Animation.easeInOut(duration: 1.1).repeatForever(autoreverses: true)
}

/// Scales to 0.96 while pressed, so custom-drawn buttons acknowledge the click.
struct PressableStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(reduceMotion ? nil : Motion.press, value: configuration.isPressed)
    }
}

/// Red dot that breathes while recording; still under Reduce Motion.
struct RecordDot: View {
    var size: CGFloat = 8
    var color: Color = Theme.record
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dim = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .opacity(dim ? 0.35 : 1)
            // Scoped to this opacity only. A repeating withAnimation in
            // onAppear would also drive any layout change in the same
            // transaction, making neighbours drift back and forth.
            .animation(reduceMotion ? nil : Motion.recordPulse, value: dim)
            .onChange(of: reduceMotion, initial: true) { _, reduceMotion in dim = !reduceMotion }
    }
}

/// Connection state as a colored dot plus word.
struct StatusDot: View {
    let model: DeviceModel
    var showsText = true

    var body: some View {
        let (text, color) = Self.describe(model)
        HStack(spacing: 5) {
            if model.isRecording {
                RecordDot(size: 7)
            } else {
                Circle().fill(color).frame(width: 7, height: 7)
            }
            if showsText { Text(text).foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text)
    }

    static func describe(_ model: DeviceModel) -> (String, Color) {
        switch model.phase {
        case .idle: (String(localized: "未连接"), .gray)
        case .connecting: (String(localized: "连接中"), .orange)
        case .online:
            if model.presentation.stalled { (String(localized: "无数据"), .orange) }
            else if model.isRecording { (String(localized: "记录中"), Theme.record) }
            else if model.isCapturingProtocol { (String(localized: "抓包中"), .green) }
            else { (String(localized: "在线"), .green) }
        case .failed: (String(localized: "错误"), .red)
        case .removed: (String(localized: "已拔出"), .gray)
        }
    }
}

extension Channel {
    /// The default chart followed by the four combinations on the RK-X3.
    static let chartPresets: [[Channel]] = [
        [.voltage, .current, .power],
        [.power],
        [.current, .power],
        [.voltage, .current],
        [.voltage, .power],
    ]

    /// Menu groups for the channel picker.
    static let groups: [(String, [Channel])] = [
        (String(localized: "电源"), [.voltage, .current, .power]),
        (String(localized: "数据线"), [.dPlus, .dMinus, .cc1, .cc2]),
        (String(localized: "累计"), [.charge, .energy, .energyShare]),
        (String(localized: "其他"), [.temperature, .phoneBattery]),
    ]
}
