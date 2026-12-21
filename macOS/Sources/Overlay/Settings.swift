import SwiftUI
import ServiceManagement
import UserNotifications
import Limits

final class Alerts: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    static func send(_ title: String, _ message: String, completion: @escaping (Error?) -> Void = { _ in }) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = message
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil),
                                               withCompletionHandler: completion)
    }
}

struct SettingsView: View {
    @AppStorage("hideFullscreen") var hideFullscreen = false
    @AppStorage("allApps") var allApps = false
    @AppStorage("followWindow") var followWindow = true
    @AppStorage("targetScreen") var targetScreen = ""
    @State private var screens = NSScreen.screens
    @AppStorage("railDisplay") var railDisplay = ""
    @AppStorage("left") var left = false
    @AppStorage("interval") var interval = 60
    @AppStorage("enableClaude") var claude = false
    @AppStorage("enableCursor") var cursor = false
    @AppStorage("alerts") var alerts = false
    @AppStorage("warning") var warning = 70
    @AppStorage("critical") var critical = 90
    @State var login = SMAppService.mainApp.status
    @State var loginError = ""
    @State var message = ""
    @State var requesting = false
    @State var denied = false
    let readings: [Provider: Reading]
    let retry: (Provider) -> Void

    @ObservedObject var diagnostics: Diagnostics
    let disconnect: () -> Void
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(0..<5, id: \.self) { index in
                    Button { diagnostics.tab = index } label: {
                        Label(["General", "Appearance", "Providers", "Notifications", "Diagnostics"][index],
                              systemImage: ["gearshape", "paintpalette", "square.grid.2x2", "bell", "stethoscope"][index])
                            .frame(maxWidth: .infinity).padding(.vertical, 7)
                            .background(diagnostics.tab == index ? Color.accentColor.opacity(0.23) : .clear,
                                        in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(diagnostics.tab == index ? .isSelected : [])
                }
            }.padding(.horizontal, 20).padding(.top, 12)
            switch diagnostics.tab {
            case 1: AppearanceSettings()
            case 4:
                DiagnosticsView(diagnostics: diagnostics, readings: readings, retry: retry, disconnect: disconnect)
            case 0:
                Form {
                    Section("Overlay") {
                        Toggle("Show rail in all apps", isOn: $allApps)
                        Toggle("Hide in full screen", isOn: $hideFullscreen)
                        Toggle("Follow active window", isOn: $followWindow)
                        Picker("Display", selection: $targetScreen) {
                            Text(followWindow ? "Follow window" : (railDisplay.isEmpty ? "Follow pointer" : "Saved position")).tag("")
                            ForEach(screens, id: \.identifier) { screen in
                                Text(screen.localizedName).tag(screen.identifier)
                            }
                            if !targetScreen.isEmpty && !screens.contains(where: { $0.identifier == targetScreen }) {
                                Text("Display disconnected").tag(targetScreen)
                            }
                        }
                        if railDisplay.isEmpty {
                            Toggle("Place rail on the left", isOn: $left)
                        } else {
                            Button("Reset Rail Position") { railDisplay = "" }
                        }
                        Text("Drag inside the window to follow it. Drop outside to fix the rail in place.").font(.callout).foregroundStyle(.secondary)
                        Picker("Codex fallback refresh", selection: $interval) {
                            ForEach([30, 60, 120, 300], id: \.self) { Text("\($0) seconds").tag($0) }
                        }
                        Text("The rail follows the active provider. In other apps, it shows the provider selected in the menu bar.").font(.callout).foregroundStyle(.secondary)
                    }
                    Section("Startup") {
                        Toggle("Launch at login", isOn: Binding(get: { login == .enabled || login == .requiresApproval }, set: setLogin))
                        if login == .requiresApproval { Text("Allow Usage Overlay in Login Items to finish setup.") }
                        if !loginError.isEmpty { Text(loginError).foregroundStyle(.orange) }
                        Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
            case 2:
                Form {
                    Section {
                        ForEach(Provider.allCases) { provider in
                            ProviderRow(provider: provider, reading: readings[provider]!,
                                        enabled: provider == .claude ? $claude : provider == .cursor ? $cursor : .constant(true),
                                        retry: { retry(provider) })
                        }
                    } footer: {
                        Text("Claude and Cursor check every five minutes using unofficial endpoints. Each sign-in is sent only to its own provider. Usage Overlay never stores tokens or changes sign-ins.")
                    }
                }
            default:
                Form {
                    Section {
                        Toggle("Notify me about usage limits", isOn: Binding(get: { alerts }, set: permission)).disabled(requesting)
                        Stepper("Warning at \(warning)% used", value: $warning, in: 1...(critical - 1))
                        Stepper("Critical at \(critical)% used", value: $critical, in: (warning + 1)...100)
                    } footer: {
                        Text("Codex warns at \(100 - warning)% remaining and turns critical at \(100 - critical)% remaining. If both thresholds are crossed together, only the critical alert is sent.")
                    }
                    Section {
                        Button("Send Test Notification") {
                            Alerts.send("Usage Overlay", "Usage notifications are working.") { error in
                                DispatchQueue.main.async { message = error == nil ? "Test submitted to macOS." : "Test failed. Check notification permissions." }
                            }
                        }.disabled(!alerts || denied)
                        if denied { Text("Allow notifications for Usage Overlay in System Settings.").foregroundStyle(.orange) }
                        if !message.isEmpty { Text(message) }
                        Button("Open Notification Settings…") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped).frame(width: 680, height: 585)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            screens = NSScreen.screens
        }
        .onAppear(perform: sync)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in sync() }
    }

    func sync() {
        login = SMAppService.mainApp.status
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            DispatchQueue.main.async { denied = settings.authorizationStatus == .denied }
        }
    }

    func setLogin(_ enable: Bool) {
        loginError = ""
        do {
            if enable { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch {
            loginError = "Couldn’t update login items. Move the app to Applications and try again. \(error.localizedDescription)"
        }
        login = SMAppService.mainApp.status
    }

    func permission(_ enable: Bool) {
        message = ""
        guard enable else { alerts = false; return }
        requesting = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, error in
            DispatchQueue.main.async {
                requesting = false
                alerts = granted
                denied = !granted
                if let error { message = error.localizedDescription }
            }
        }
    }
}

struct ProviderRow: View {
    let provider: Provider
    @ObservedObject var reading: Reading
    @Binding var enabled: Bool
    let retry: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Toggle(isOn: $enabled) {
                HStack { ProviderIcon(provider: provider); Text(provider.rawValue).font(.headline) }
            }.disabled(provider == .codex)
            Text(provider == .claude ? "Read Claude Code’s default Keychain sign-in for Anthropic usage." :
                 provider == .cursor ? "Read the Cursor editor’s saved sign-in for plan usage." : "Use the local Codex App Server.")
                .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
            if enabled {
                HStack {
                    Text(reading.busy ? "Connecting…" : reading.status).font(.callout).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Refresh", action: retry).disabled(reading.busy)
                }
            }
        }.padding(.vertical, 3)
    }
}
