import SwiftUI
import RykenData

/// Show the estimate beside the measured Wh in live and saved recordings.
struct BatteryCapacityButton: View {
    let energy: Float
    @State private var shown = false

    var body: some View {
        Button { shown.toggle() } label: {
            Label("估算电池容量", systemImage: "info.circle")
                .labelStyle(.iconOnly)
                .foregroundStyle(.tint)
        }
        .buttonStyle(.plain)
        .help("估算电池容量")
        .popover(isPresented: $shown) {
            BatteryCapacityView(energy: energy)
        }
    }
}

struct BatteryCapacityView: View {
    let energy: Float
    @AppStorage("capacityBatteryVoltage") private var voltage = 3.8
    @AppStorage("capacityEfficiencyPercent") private var efficiency = 90.0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("估算电池容量").font(.headline)
            if let capacity = estimatedMilliampHours(energyWh: Double(energy), batteryVoltage: voltage,
                                                     efficiencyPercent: efficiency) {
                Text(verbatim: "\(capacity.formatted(.number.precision(.fractionLength(0...1)))) mAh")
                    .font(.title.monospacedDigit()).textSelection(.enabled)
            } else if !energy.isFinite || energy < 0 {
                Text("无法用当前能量估算容量。").foregroundStyle(.secondary)
            } else {
                Text("电压和效率必须大于零，效率不能超过 100%。").foregroundStyle(.orange)
            }
            Divider()
            HStack {
                Text("能量")
                Spacer()
                Text(Fmt.wattHours(energy)).monospacedDigit()
            }
            input("电池电压", value: $voltage, unit: "V")
            input("转换效率", value: $efficiency, unit: "%")
            Text("mAh = Wh ÷ 电池电压 × 转换效率 × 1000")
                .font(.caption).foregroundStyle(.secondary)
        }
        .font(.callout)
        .padding(16)
        .frame(width: 296)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func input(_ label: LocalizedStringKey, value: Binding<Double>, unit: String) -> some View {
        HStack(spacing: 4) {
            Text(label)
            Spacer()
            TextField(label, value: value, format: .number.grouping(.never))
                .labelsHidden().multilineTextAlignment(.trailing).frame(width: 72)
            Text(unit).foregroundStyle(.secondary).frame(width: 12)
        }
    }
}
