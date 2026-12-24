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

/// Space available to the detail card, updated as the rail and tracked window move.
final class CardLayout: ObservableObject {
    @Published var width: CGFloat = 260
    @Published var maxHeight: CGFloat = 600
}

/// Lets card buttons work on the first click while another app stays active.
final class CardHost: NSHostingView<Details> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct LimitRow: View {
    let row: Limits.Window
    let title: String
    let provider: Provider
    let roomy: Bool
    var options = PresentationOptions()
    var body: some View {
        let mode = options.mode(provider)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(title).font(.callout.weight(.medium)).lineLimit(1)
                Spacer(minLength: 8)
                Text(row.percentage(for: provider, mode: mode))
                    .font(.system(size: roomy ? 20 : 17, weight: .semibold, design: .rounded)).monospacedDigit()
                Text(mode == .remaining ? "left" : "used").font(.caption).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(title), \(row.summary(for: provider, mode: mode))")
            UsageBar(row: row, provider: provider)
            if let seconds = row.resetsAt {
                let date = Date(timeIntervalSince1970: seconds)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let countdown = Text(ResetClock.text(until: seconds, now: context.date.timeIntervalSince1970))
                        .monospacedDigit().lineLimit(1)
                    // Drop the reset time before the countdown when space is tight.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            countdown
                            Spacer(minLength: 8)
                            Text(Calendar.current.isDate(date, inSameDayAs: context.date)
                                 ? date.formatted(date: .omitted, time: .shortened)
                                 : date.formatted(.dateTime.weekday().hour().minute()))
                                .lineLimit(1)
                        }
                        countdown
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
                .help("Resets " + date.formatted(.dateTime.weekday().month().day().hour().minute()))
            }
        }
    }
}

struct Details: View {
    @AppStorage("pinDetails") var pinned = false
    @AppStorage("enableClaude") var claude = false
    @AppStorage("enableCursor") var cursor = false
    var options = PresentationOptions()
    let readings: [Provider: Reading]
    @ObservedObject var reading: Reading
    @ObservedObject var layout: CardLayout
    let refresh: () -> Void

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
        .frame(width: layout.width)
        .frame(maxHeight: layout.maxHeight)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(0.14)))
    }

    private var content: some View {
        let others = Provider.others(excluding: reading.provider, claude: claude, cursor: cursor)
        let roomy = layout.width >= 260
        return VStack(alignment: .leading, spacing: roomy ? 16 : 13) {
            header
            if reading.rows.isEmpty {
                Text(reading.busy ? "Checking usage…" : reading.status)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(reading.rows.indices, id: \.self) { i in
                LimitRow(row: reading.rows[i], title: title(i), provider: reading.provider, roomy: roomy)
            }
            if options.others && !others.isEmpty {
                Divider()
                Text("Other providers").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(others) { provider in
                    if let other = readings[provider] { OtherReading(reading: other) }
                }
            }
        }
        .padding(roomy ? 16 : 13)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var header: some View {
        HStack(spacing: 8) {
            ProviderIcon(provider: reading.provider)
            VStack(alignment: .leading, spacing: 1) {
                Text(reading.provider.rawValue).font(.headline)
                if !reading.rows.isEmpty {
                    Text(reading.busy ? "Refreshing…" : reading.status)
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            action(pinned ? "pin.fill" : "pin", pinned ? "Unpin details" : "Pin details", tint: pinned ? .accentColor : .secondary) { pinned.toggle() }
            action("arrow.clockwise", "Refresh usage", tint: .secondary, run: refresh).disabled(reading.busy)
        }
    }

    private func title(_ index: Int) -> String {
        let label = reading.rows[index].label
        return reading.provider == .cursor ? "Included usage" : label == "Limit" ? (index == 0 ? "Primary" : "Secondary") : label
    }

    private func action(_ symbol: String, _ label: String, tint: Color, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: symbol).foregroundStyle(tint).frame(width: 24, height: 24).contentShape(Rectangle())
        }.buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
}
