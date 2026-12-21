import SwiftUI
import Limits

struct ProviderIcon: View {
    let provider: Provider
    var size: CGFloat = 20
    static let images: [Provider: NSImage] = {
        var icons: [Provider: NSImage] = [:]
        for provider in Provider.allCases {
            if let url = Bundle.main.url(forResource: provider.rawValue.lowercased(), withExtension: "png"),
               let image = NSImage(contentsOf: url) {
                icons[provider] = image
            }
        }
        return icons
    }()

    var body: some View {
        Group {
            if let icon = Self.images[provider] {
                Image(nsImage: icon).resizable().interpolation(.high).scaledToFit()
            } else {
                Image(systemName: provider == .claude ? "sun.max.fill" : provider == .cursor ? "cube.fill" : "chevron.left.forwardslash.chevron.right")
                    .resizable().scaledToFit()
            }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct PresentationOptions: DynamicProperty {
    @AppStorage("animateUsage") var animate = true
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @AppStorage("showPercentage") var percentage = true
    @AppStorage("showProviderIcon") var icon = true
    @AppStorage("otherProviders") var others = true
    @AppStorage("warning") var warning = 70
    @AppStorage("critical") var critical = 90
    @AppStorage(UsageMode.key(.codex)) var codex = UsageMode.remaining
    @AppStorage(UsageMode.key(.claude)) var claude = UsageMode.used
    @AppStorage(UsageMode.key(.cursor)) var cursor = UsageMode.used

    var animation: Animation? { animate && !reduceMotion ? .easeInOut(duration: 0.35) : nil }
    func mode(_ provider: Provider) -> UsageMode {
        switch provider {
        case .codex: return codex
        case .claude: return claude
        case .cursor: return cursor
        }
    }
}

struct AppearanceSettings: View {
    @AppStorage("theme") var theme = "system"
    var options = PresentationOptions()

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Theme", selection: $theme) {
                    Text("System").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }.pickerStyle(.segmented)
                Toggle("Show provider icon on rail", isOn: options.$icon)
                Toggle("Show percentage below rail", isOn: options.$percentage)
                Toggle("Animate usage changes", isOn: options.$animate)
                    .disabled(options.reduceMotion)
                if options.reduceMotion {
                    Text("Reduce Motion is enabled in macOS. Usage changes appear instantly.").foregroundStyle(.secondary)
                }
                Toggle("Show other enabled providers in details", isOn: options.$others)
            }
            Section {
                selection(.codex, options.$codex)
                selection(.claude, options.$claude)
                selection(.cursor, options.$cursor)
            } header: {
                Text("Percentage display")
            } footer: {
                Text("Applies to the rail, menu bar and detail card. Warning colors and notification thresholds always use the percentage consumed.")
            }
        }
    }

    private func selection(_ provider: Provider, _ mode: Binding<UsageMode>) -> some View {
        HStack {
            ProviderIcon(provider: provider)
            Text(provider.rawValue)
            Spacer()
            Picker(provider.rawValue, selection: mode) {
                Text("Remaining").tag(UsageMode.remaining)
                Text("Used").tag(UsageMode.used)
            }.labelsHidden().pickerStyle(.segmented).frame(width: 215)
        }
    }
}
