import SwiftUI
import RykenChart
import RykenData

/// Window of an opened file.
struct DocumentView: View {
    let document: RykenDocument
    let fileURL: URL?

    var body: some View {
        switch document.content {
        case .recording(let rec):
            RecordingDocumentView(recording: rec)
        case .protocolLog(let log, _, _):
            ProtocolLogView(log: log, live: false)
                .frame(minWidth: 900, minHeight: 560)
                .navigationSubtitle(log.kind == .pd ? String(localized: "PD 抓包 · \(log.messages.count) 条报文")
                                                      : String(localized: "UFCS 抓包 · \(log.messages.count) 条报文"))
        }
    }
}

private struct RecordingDocumentView: View {
    let recording: Recording
    @State private var data: ChartData?
    @AppStorage("chartChannels") private var stored = "voltage,current,power"

    private var channels: Binding<[Channel]> {
        Binding(get: { stored.split(separator: ",").compactMap { Channel(rawValue: String($0)) } },
                set: { stored = $0.map(\.rawValue).joined(separator: ",") })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            RecordingSummary(recording: recording)
            if let data {
                ChartView(source: .document(data), version: data.count, dataEndMs: Double(data.endMs),
                          startDate: recording.timeStyle == .wallClock ? recording.startDate : nil, channels: channels)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(minWidth: 760, minHeight: 520)
        .task {
            let rec = recording
            let built = await Task.detached(priority: .userInitiated) {
                ChartData(recording: rec, pyramids: ChartData.pyramids(for: rec))
            }.value
            data = built
        }
    }
}

/// Title and facts of a recording, as a row of labeled values.
struct RecordingSummary: View {
    let recording: Recording

    var body: some View {
        let last = recording.isEmpty ? nil : recording[recording.count - 1]
        HStack(alignment: .lastTextBaseline, spacing: 22) {
            VStack(alignment: .leading, spacing: 1) {
                Text(recording.title).font(.title3.weight(.semibold))
                if let start = recording.startDate {
                    Text(TimeText.wallClock(start)).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            fact("时长", TimeText.elapsed(milliseconds: recording.time.last ?? 0))
            fact("点数", "\(recording.count)")
            fact("间隔", "\(recording.intervalMs) ms")
            if let last {
                fact("电量", String(format: "%.4f Ah", last.charge))
                HStack(alignment: .lastTextBaseline, spacing: 5) {
                    fact("能量", Fmt.wattHours(last.energy))
                    BatteryCapacityButton(energy: last.energy)
                }
            }
        }
    }

    private func fact(_ label: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.callout.monospacedDigit())
        }
    }
}
