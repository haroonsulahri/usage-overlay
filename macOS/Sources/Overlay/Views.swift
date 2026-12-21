import SwiftUI
import Limits

extension Limits.Window {
    func tint(_ warning: Int, _ critical: Int) -> Color {
        usedPercent >= Double(critical) ? .red : usedPercent >= Double(warning) ? .orange : Color(red: 0.25, green: 0.8, blue: 0.5)
    }

}

final class Reading: ObservableObject {
    let provider: Provider
    @Published var lastSuccess: Date?
    @Published var latency: Int?
    @Published var due = Date.distantPast
    var session: CodexSession?
    var work: Task<Void, Never>?
    var generation = 0
    var crossings = Crossings()
    init(_ provider: Provider) { self.provider = provider }
    func reset() {
        generation += 1
        session?.stop()
        session = nil
        work?.cancel()
        work = nil
        lastSuccess = nil
        latency = nil
        rows = []
        busy = false
        due = .distantPast
        status = "Waiting for refresh"
        crossings = Crossings()
    }
    @Published var rows: [Limits.Window] = []
    @Published var status = "Waiting for refresh"
    @Published var busy = false
}

struct Rail: View {
    var options = PresentationOptions()
    @ObservedObject var reading: Reading
    var body: some View {
        let first = reading.rows.first
        let mode = options.mode(reading.provider)
        let value = first?.displayedPercent(for: reading.provider, mode: mode)
        let length: CGFloat = 100 + (options.icon ? 0 : 24) + (options.percentage ? 0 : 18)
        VStack(spacing: 7) {
            if options.icon { ProviderIcon(provider: reading.provider, size: 19) }
            ZStack(alignment: .bottom) {
                Capsule().fill(.primary.opacity(0.13))
                if let first, let value {
                    Capsule().fill(first.tint(options.warning, options.critical))
                        .frame(height: length * value / 100)
                        .animation(options.animation, value: value)
                } else if reading.busy {
                    ProgressView().controlSize(.mini)
                }
            }.frame(width: 10, height: length)
            if options.percentage || first == nil {
                Text(first?.percentage(for: reading.provider, mode: mode) ?? (reading.busy ? "…" : "!"))
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(first?.tint(options.warning, options.critical) ?? .orange)
                    .contentTransition(.numericText(value: value ?? 0))
                    .animation(options.animation, value: value)
            }
        }
        .frame(width: 36, height: 166)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.primary.opacity(0.14)))
        .accessibilityLabel("\(reading.provider.rawValue) usage \(first?.summary(for: reading.provider, mode: mode) ?? reading.status)")
    }
}

struct UsageBar: View {
    let row: Limits.Window
    let provider: Provider
    var options = PresentationOptions()
    var body: some View {
        let value = row.displayedPercent(for: provider, mode: options.mode(provider))
        GeometryReader { bar in
            Capsule().fill(.primary.opacity(0.12))
            Capsule().fill(row.tint(options.warning, options.critical))
                .frame(width: bar.size.width * value / 100)
                .animation(options.animation, value: value)
        }.frame(height: 6)
    }
}

struct OtherReading: View {
    @ObservedObject var reading: Reading
    var options = PresentationOptions()
    var body: some View {
        let provider = reading.provider
        VStack(spacing: 5) {
            HStack(spacing: 6) {
                ProviderIcon(provider: provider, size: 16)
                Text(provider.rawValue).fontWeight(.medium)
                Spacer()
                if let row = reading.rows.first {
                    Text(row.summary(for: provider, mode: options.mode(provider))).monospacedDigit()
                } else {
                    Text(reading.busy ? "Checking…" : "Unavailable").foregroundStyle(.secondary)
                }
            }.font(.callout)
            if let row = reading.rows.first { UsageBar(row: row, provider: provider) }
        }.help(reading.status)
    }
}

struct Details: View {
    @AppStorage("pinDetails") var pinned = false
    @AppStorage("enableClaude") var claude = false
    @AppStorage("enableCursor") var cursor = false
    var options = PresentationOptions()
    let readings: [Provider: Reading]
    @ObservedObject var reading: Reading
    let refresh: () -> Void
    var body: some View {
        let others = Provider.others(excluding: reading.provider, claude: claude, cursor: cursor)
        let mode = options.mode(reading.provider)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                ProviderIcon(provider: reading.provider)
                Text(reading.provider.rawValue).font(.headline)
                Spacer()
                Button { pinned.toggle() } label: {
                    Image(systemName: pinned ? "pin.fill" : "pin")
                        .foregroundStyle(pinned ? Color.accentColor : Color.secondary)
                }.buttonStyle(.plain).help(pinned ? "Unpin details" : "Pin details")
                    .accessibilityLabel(pinned ? "Unpin details" : "Pin details")
                Button(action: refresh) { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.plain).disabled(reading.busy).help("Refresh usage")
            }
            ForEach(reading.rows.indices, id: \.self) { i in
                let row = reading.rows[i]
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(reading.provider == .cursor ? "Included usage" : row.label == "Limit" ? (i == 0 ? "Primary" : "Secondary") : row.label)
                        Spacer()
                        Text(row.summary(for: reading.provider, mode: mode)).monospacedDigit().bold()
                    }
                    UsageBar(row: row, provider: reading.provider)
                    if let seconds = row.resetsAt {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text(ResetClock.text(until: seconds, now: context.date.timeIntervalSince1970))
                                .font(.callout.monospacedDigit()).foregroundStyle(.primary)
                        }
                        Text("\(Date(timeIntervalSince1970: seconds).formatted(.dateTime.weekday().month().day().hour().minute()))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if options.others && !others.isEmpty {
                Divider()
                Text("Other providers").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(others) { provider in
                    if let other = readings[provider] { OtherReading(reading: other) }
                }
            }
            Divider()
            Text(reading.busy ? "Refreshing…" : reading.status)
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(17).frame(width: 260)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(.primary.opacity(0.14)))
    }
}
