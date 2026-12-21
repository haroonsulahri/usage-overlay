import SwiftUI
import Limits

final class Diagnostics: ObservableObject {
    @Published var tab = 0
    @Published var checking = false
    @Published var result: Updates.Result?
    @Published var checked: Date?
    @Published var logMessage = ""
    @Published var paused = false
    @Published var offline = false
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.6.0"
    let log = LocalLog(directory: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Usage Overlay"))

    func record(_ event: LocalLog.Event, provider: Provider? = nil, duration: Int? = nil) {
        do {
            try log.append(event, provider: provider, milliseconds: duration)
            if !logMessage.isEmpty { logMessage = "" }
        } catch { logMessage = "Couldn’t write the local log." }
    }

    func check() {
        guard !checking else { return }
        checking = true
        Task { @MainActor in
            let response = await Updates.check(installed: version)
            result = response
            checking = false
            checked = Date()
            switch response {
            case .available: record(.updateAvailable)
            case .tagged: record(.updateLimited)
            case .current: record(.current)
            case .noBuild: record(.noMacBuild)
            case .limited: record(.updateLimited)
            case .failed: record(.updateFailed)
            }
        }
    }

    var updateText: String {
        if checking { return "Checking GitHub…" }
        switch result {
        case .available(let tag): return "New macOS release available · \(tag)"
        case .tagged(let tag): return "New macOS tag · \(tag). Check Releases for a compatible download."
        case .current: return "You’re up to date."
        case .noBuild: return "No compatible macOS build found in recent releases."
        case .limited: return "GitHub rate limit reached. Couldn’t verify a compatible build. Try later or view releases."
        case .failed: return "Couldn’t check GitHub. Check your connection and retry."
        case nil: return "Checks GitHub on demand. Updates are installed manually."
        }
    }

    func reveal() {
        if FileManager.default.fileExists(atPath: log.file.path) {
            NSWorkspace.shared.activateFileViewerSelecting([log.file])
        } else if !NSWorkspace.shared.open(log.directory) { logMessage = "No logs available." }
    }
}

struct DiagnosticsView: View {
    @ObservedObject var diagnostics: Diagnostics
    let readings: [Provider: Reading]
    let retry: (Provider) -> Void
    let disconnect: () -> Void
    @AppStorage("enableClaude") var claude = false
    @AppStorage("enableCursor") var cursor = false
    @State private var confirm = false

    var body: some View {
        Form {
            Section("Connections") {
                ForEach(Provider.allCases) { provider in
                    ConnectionRow(reading: readings[provider]!,
                                  enabled: provider == .codex || (provider == .claude ? claude : cursor),
                                  paused: diagnostics.paused, offline: provider == .codex && diagnostics.offline,
                                  retry: { retry(provider) }, disconnect: disconnect)
                }
            }
            Section("Usage Overlay · v\(diagnostics.version)") {
                HStack {
                    Button("Check for Updates", action: diagnostics.check).disabled(diagnostics.checking)
                    Link("View Releases", destination: URL(string: Updates.page)!)
                    Spacer()
                    if let date = diagnostics.checked {
                        Text(date, style: .time).foregroundStyle(.secondary)
                    }
                }
                Text(diagnostics.updateText).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            Section("Local logs") {
                HStack {
                    Button("Show in Finder", action: diagnostics.reveal)
                    Button("Clear Logs…") { confirm = true }
                    Spacer()
                    Text("2 files · 512 KB total limit").foregroundStyle(.secondary)
                }
                Text(diagnostics.logMessage.isEmpty ? "Only timestamps, provider names, events and response times are saved locally." : diagnostics.logMessage)
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }.alert("Clear local logs?", isPresented: $confirm) {
            Button("Cancel", role: .cancel) {}
            Button("Clear", role: .destructive) {
                do { try diagnostics.log.clear(); diagnostics.logMessage = "Logs cleared." }
                catch { diagnostics.logMessage = "Couldn’t clear the logs." }
            }
        } message: { Text("This permanently deletes Usage Overlay’s current and previous log files.") }
    }
}

private struct ConnectionRow: View {
    @ObservedObject var reading: Reading
    let enabled: Bool
    let paused: Bool
    let offline: Bool
    let retry: () -> Void
    let disconnect: () -> Void

    var body: some View {
        let active = enabled && !paused && !offline
        let status = !enabled ? "Off" : offline ? "Disconnected" : paused ? "Paused" :
            reading.busy ? "Checking…" : reading.rows.isEmpty ? "Unavailable" : reading.provider == .codex ? "Listening" : "Connected"
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Circle().fill(!active ? Color.secondary : reading.busy ? .blue : reading.rows.isEmpty ? .orange : .green)
                    .frame(width: 8, height: 8)
                ProviderIcon(provider: reading.provider, size: 16)
                Text(reading.provider.rawValue).bold()
                Text(status).foregroundStyle(.secondary)
                Spacer()
                if reading.provider == .codex {
                    Button(offline ? "Reconnect" : "Disconnect", action: disconnect)
                }
                if active { Button("Test", action: retry).disabled(reading.busy) }
            }
            if active {
                if reading.rows.isEmpty && !reading.busy {
                    Text(reading.status).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    if let success = reading.lastSuccess {
                        Text("Last success \(success.formatted(date: .omitted, time: .standard))")
                    }
                    if let ms = reading.latency { Text("Last check \(ms) ms") }
                    if !reading.busy && reading.due > .distantPast && reading.due < .distantFuture {
                        Text("Next \(reading.due.formatted(date: .omitted, time: .standard))")
                    }
                }.foregroundStyle(.secondary).monospacedDigit()
            }
        }.font(.callout)
    }
}
