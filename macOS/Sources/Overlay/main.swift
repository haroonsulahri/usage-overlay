import Foundation
import UserNotifications
import Limits

if CommandLine.arguments.contains("--check") {
    do {
        let rows = try fetch()
        print("Codex returned \(rows.count) main windows, \(rows.filter { $0.resetsAt != nil }.count) reset times")
    } catch {
        print(error)
        exit(1)
    }
}
else {
    let app = NSApplication.shared
    let delegate = Controller()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
import SwiftUI

final class Controller: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let readings = Dictionary(uniqueKeysWithValues: Provider.allCases.map { ($0, Reading($0)) })
    var settingsWindow: NSWindow?
    var displayed: Provider?
    let alerts = Alerts()
    let diagnostics = Diagnostics()
    var lastInterval = 0
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let prefs = UserDefaults.standard
    let rail = RailPanel()
    let card = NSPanel()
    let layout = CardLayout()
    let tracker = WindowTracker()
    var appliedTheme = ""
    var pinned: Bool { prefs.bool(forKey: "pinDetails") }
    var pauseUntil = Date.distantPast
    var nextCheck = Date.distantPast
    var authStamp = ""
    var expanded = false
    var paused: Bool { pauseUntil > Date() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        signal(SIGPIPE, SIG_IGN)
        #if LIVE_TESTS
        if let check = CommandLine.arguments.dropFirst().first,
           ["--claude-check", "--cursor-check", "--login-check", "--notification-check"].contains(check) {
            UNUserNotificationCenter.current().delegate = alerts
            Task { @MainActor in
                switch check {
                case "--claude-check": await LiveCheck.provider(.claude)
                case "--cursor-check": await LiveCheck.provider(.cursor)
                case "--login-check": await LiveCheck.login()
                default: await LiveCheck.notify()
                }
                NSApp.terminate(nil)
            }
            return
        }
        #endif
        diagnostics.record(.launch)
        prefs.register(defaults: ["warning": 70, "critical": 90, "interval": 60])
        UNUserNotificationCenter.current().delegate = alerts
        item.button?.image = NSImage(systemSymbolName: "gauge.with.dots.needle.50percent", accessibilityDescription: "Usage Overlay")
        item.button?.imagePosition = .imageLeading
        item.button?.title = " …"
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        rail.onClick = { [weak self] in self?.togglePin() }
        rail.onDrag = { [weak self] in
            self?.expanded = false
            self?.card.orderOut(nil)
        }
        for panel in [rail, card] {
            panel.styleMask = [.borderless, .nonactivatingPanel]
            panel.isFloatingPanel = true
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = true
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
        }
        tick()
        if CommandLine.arguments.contains("--diagnostics") { showDiagnostics() }
        else if CommandLine.arguments.contains("--settings") { settings() }
        Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in self?.tick() }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector?, _ key: String = "") {
            menu.addItem(withTitle: title, action: action, keyEquivalent: key).target = self
        }
        let reading = readings[selected]!
        add("Usage Overlay  ·  " + selected.rawValue, nil)
        for row in reading.rows {
            add("\(row.label)   \(row.summary(for: reading.provider, mode: .selected(reading.provider)))", nil)
            if let reset = row.resetsAt {
                add("Resets " + Date(timeIntervalSince1970: reset).formatted(), nil)
            }
        }
        add(paused ? "Paused" : reading.status, nil)
        menu.addItem(.separator())
        if reading.provider == .codex && diagnostics.offline {
            add("Reconnect Codex", #selector(toggleCodex), "r")
        } else {
            add("Refresh Now", paused || reading.busy ? nil : #selector(refresh), "r")
        }
        add(paused ? "Resume" : "Pause for 15 Minutes", #selector(pause))
        menu.addItem(.separator())
        if enabled(.claude) || enabled(.cursor) {
            add("Default outside provider apps", nil)
            for provider in Provider.allCases where enabled(provider) {
                add(provider.rawValue, #selector(choose(_:)))
                menu.items.last?.representedObject = provider.rawValue
                menu.items.last?.state = preferred == provider ? .on : .off
            }
            menu.addItem(.separator())
        }
        add("Pin Details", #selector(togglePin))
        menu.items.last?.state = pinned ? .on : .off
        add("Show Rail in All Apps", #selector(visibility))
        menu.items.last?.state = prefs.bool(forKey: "allApps") ? .on : .off
        if (prefs.string(forKey: "railDisplay") ?? "").isEmpty {
            add("Place Rail on Left", #selector(position))
            menu.items.last?.state = prefs.bool(forKey: "left") ? .on : .off
        } else {
            add("Reset Rail Position", #selector(resetPosition))
        }
        menu.addItem(.separator())
        add("Settings…", #selector(settings), ",")
        add("Connection Diagnostics…", #selector(showDiagnostics))
        add("Show Logs in Finder", #selector(showLogs))
        add("Check for Updates…", #selector(checkUpdates))
        add("Quit Usage Overlay", #selector(quit), "q")
    }

    @objc func togglePin() { prefs.set(!pinned, forKey: "pinDetails") }
    @objc func quit() { NSApp.terminate(nil) }
    @objc func visibility() { prefs.set(!prefs.bool(forKey: "allApps"), forKey: "allApps") }
    @objc func resetPosition() { prefs.set("", forKey: "railDisplay") }
    @objc func position() { prefs.set(!prefs.bool(forKey: "left"), forKey: "left") }
    func enabled(_ provider: Provider) -> Bool {
        provider == .codex || prefs.bool(forKey: provider.preference)
    }

    var selected: Provider {
        if let active = Provider.active(NSWorkspace.shared.frontmostApplication?.bundleIdentifier), enabled(active) { return active }
        return preferred
    }

    var preferred: Provider {
        guard let name = prefs.string(forKey: "preferred"), let p = Provider(rawValue: name), enabled(p) else { return .codex }
        return p
    }

    func display(_ provider: Provider) {
        let reading = readings[provider]!
        if displayed != provider {
            displayed = provider
            rail.contentView = NSHostingView(rootView: Rail(reading: reading))
            card.contentView = CardHost(rootView: Details(readings: readings, reading: reading, layout: layout) { [weak self] in self?.start(provider) })
        }
        let prefix = enabled(.claude) || enabled(.cursor) ? String(provider.rawValue.prefix(2)) + " " : ""
        let value = reading.rows.first?.percentage(for: provider, mode: .selected(provider)) ?? (reading.busy ? "…" : "!")
        let title = paused ? " Ⅱ" : " " + prefix + value
        if item.button?.title != title { item.button?.title = title }
        let tooltip = provider.rawValue + " · " + (paused ? "Paused" : [reading.rows.first?.summary(for: provider, mode: .selected(provider)), reading.status].compactMap { $0 }.joined(separator: " · "))
        if item.button?.toolTip != tooltip { item.button?.toolTip = tooltip }
    }

    @objc func showLogs() { diagnostics.reveal() }
    @objc func showDiagnostics() {
        diagnostics.tab = 4
        settings()
    }
    @objc func checkUpdates() {
        showDiagnostics()
        diagnostics.check()
    }

    @objc func toggleCodex() {
        diagnostics.offline.toggle()
        readings[.codex]?.reset()
        diagnostics.record(diagnostics.offline ? .disconnected : .reconnected, provider: .codex)
        if diagnostics.offline {
            readings[.codex]?.status = "Disconnected. Reconnect in Diagnostics."
        } else { start(.codex) }
    }

    @objc func settings() {
        if settingsWindow == nil {
            let view = SettingsView(readings: readings, retry: { [weak self] provider in self?.start(provider) },
                                    diagnostics: diagnostics, disconnect: { [weak self] in self?.toggleCodex() })
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "Usage Overlay Settings"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc func choose(_ sender: NSMenuItem) {
        prefs.set(sender.representedObject as? String, forKey: "preferred")
    }

    @objc func pause() {
        pauseUntil = paused ? .distantPast : Date().addingTimeInterval(900)
        diagnostics.record(paused ? .paused : .resumed)
        for reading in readings.values {
            reading.reset()
            reading.status = paused ? "Paused" : "Waiting for refresh"
        }
        nextCheck = .distantPast
    }

    @objc func refresh() { start(selected) }

    func start(_ provider: Provider) {
        let reading = readings[provider]!
        guard enabled(provider), !reading.busy, !paused, !(provider == .codex && diagnostics.offline) else { return }
        reading.busy = true
        if provider == .codex {
            if let session = reading.session { session.refresh() }
            else { connect(reading) }
            return
        }
        let started = ProcessInfo.processInfo.systemUptime
        let generation = reading.generation
        reading.work = Task { @MainActor [weak self] in
            var event = LocalLog.Event.connected
            do {
                let rows = try await Accounts.read(provider)
                guard let self, reading.generation == generation, self.enabled(provider) else { return }
                self.accept(rows, for: reading)
            } catch {
                guard reading.generation == generation else { return }
                switch error {
                case Failure.missing: event = .missingCLI
                case Failure.timeout, URLError.timedOut: event = .timedOut
                case Failure.account: event = .signInRequired
                case let issue as AccountError: event = issue.event
                default: event = .unavailable
                }
                reading.rows = []
                reading.status = (error as? Failure)?.rawValue ?? (error as? AccountError)?.message ??
                    "Couldn’t reach \(provider.rawValue). Check your connection and retry."
            }
            guard let self, reading.generation == generation else { return }
            reading.latency = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
            self.diagnostics.record(event, provider: provider, duration: reading.latency)
            self.schedule(reading)
            self.display(self.selected)
        }
    }

    func accept(_ rows: [Limits.Window], for reading: Reading) {
        let provider = reading.provider
        reading.lastSuccess = Date()
        reading.rows = rows
        reading.status = "Updated " + Date().formatted(date: .omitted, time: .standard)
        let events = reading.crossings.update(rows, warning: prefs.integer(forKey: "warning"),
                                               critical: prefs.integer(forKey: "critical"))
        if prefs.bool(forKey: "alerts") {
            for (row, level) in events {
                let label = provider == .cursor ? "Included usage" : row.label
                Alerts.send("\(provider.rawValue) · \(level)% used", "\(label) · \(row.summary(for: provider, mode: .selected(provider)))")
            }
        }
    }

    func schedule(_ reading: Reading) {
        reading.busy = false
        reading.work = nil
        let interval = reading.provider == .codex ? prefs.integer(forKey: "interval") : 300
        reading.due = reading.status.hasPrefix("Keychain access") ? .distantFuture : Date().addingTimeInterval(Double(interval))
        if let reset = reading.rows.compactMap(\.resetsAt).filter({ $0 > Date().timeIntervalSince1970 }).min() {
            reading.due = min(reading.due, Date(timeIntervalSince1970: reset + 1))
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        readings[.codex]?.session?.stop()
    }

    private let serverQueue = DispatchQueue(label: "com.haroone.overlay.codex", qos: .utility)

    func connect(_ reading: Reading) {
        let session = CodexSession()
        reading.session = session
        serverQueue.async { [weak self] in
            do {
                try session.run { event in
                    DispatchQueue.main.async { [weak self] in
                        guard let self, reading.session === session else { return }
                        switch event {
                        case .invalidated:
                            reading.rows = []
                            reading.lastSuccess = nil
                            reading.crossings = Crossings()
                            reading.busy = true
                            reading.status = "Checking Codex account…"
                        case .checking:
                            reading.busy = true
                        case .reading(let rows, let duration, let triggered):
                            self.accept(rows, for: reading)
                            reading.latency = duration
                            self.diagnostics.record(triggered ? .liveUpdate : .connected, provider: .codex, duration: duration)
                            self.schedule(reading)
                        }
                        self.display(self.selected)
                    }
                }
            } catch {
                let failure = (error as? Failure) ?? .connection
                DispatchQueue.main.async { [weak self] in
                    guard let self, reading.session === session else { return }
                    reading.session = nil
                    reading.busy = false
                    reading.rows = []
                    reading.status = failure.rawValue
                    let event: LocalLog.Event
                    switch failure {
                    case .missing: event = .missingCLI
                    case .connection: event = .unavailable
                    case .account: event = .signInRequired
                    case .timeout: event = .timedOut
                    }
                    self.diagnostics.record(event, provider: .codex)
                    reading.due = Date().addingTimeInterval(failure == .connection ? 5 : 30)
                    self.display(self.selected)
                }
            }
        }
    }

    func tick() {
        if diagnostics.paused != paused { diagnostics.paused = paused }
        if Date() >= nextCheck {
            nextCheck = Date().addingTimeInterval(1)
            let home = ProcessInfo.processInfo.environment["CODEX_HOME"] ?? NSHomeDirectory() + "/.codex"
            let attrs = try? FileManager.default.attributesOfItem(atPath: home + "/auth.json")
            let stamp = "\((attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)-\(attrs?[.size] ?? 0)"
            if stamp != authStamp {
                authStamp = stamp
                readings[.codex]?.reset()
            }
            let interval = prefs.integer(forKey: "interval")
            if interval != lastInterval {
                lastInterval = interval
                readings[.codex]?.due = .distantPast
            }
            for (provider, reading) in readings {
                if provider == .codex && diagnostics.offline {
                    if reading.status != "Disconnected. Reconnect in Diagnostics." { reading.status = "Disconnected. Reconnect in Diagnostics." }
                    continue
                }
                if !enabled(provider) {
                    if reading.busy || reading.due != .distantPast { reading.reset() }
                } else if !paused && Date() >= reading.due {
                    start(provider)
                }
            }
        }
        let theme = prefs.string(forKey: "theme") ?? "system"
        if appliedTheme != theme {
            appliedTheme = theme
            switch theme {
            case "light": NSApp.appearance = NSAppearance(named: .aqua)
            case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
            default: NSApp.appearance = nil
            }
        }
        if rail.dragging { return }
        display(selected)
        let pointer = NSEvent.mouseLocation
        let active = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let visible = !paused && (prefs.bool(forKey: "allApps") || Provider.active(active).map(enabled) == true)
        let track = prefs.object(forKey: "followWindow") as? Bool ?? true
        let window = visible && (track || prefs.bool(forKey: "hideFullscreen")) ? tracker.frontWindow() : nil
        guard visible,
              let (frame, area) = rail.destination(at: pointer, window: window),
              !prefs.bool(forKey: "hideFullscreen") || !tracker.shouldHide(on: area, window: window) else {
            if rail.isVisible { rail.orderOut(nil) }
            if card.isVisible { card.orderOut(nil) }
            expanded = false
            return
        }
        if rail.frame != frame { rail.setFrame(frame, display: true) }
        if !rail.isVisible { rail.orderFrontRegardless() }
        let width = Placement.detailWidth(for: frame, window: window, in: area)
        let maxHeight = Placement.detailHeight(in: area)
        if layout.width != width { layout.width = width }
        if layout.maxHeight != maxHeight { layout.maxHeight = maxHeight }
        card.contentView?.layoutSubtreeIfNeeded()
        let height = card.contentView?.fittingSize.height ?? 180
        let detail = Placement.detail(for: frame, size: CGSize(width: width, height: height), in: area)
        expanded = pinned || frame.contains(pointer) || (expanded && detail.union(frame).insetBy(dx: -4, dy: -4).contains(pointer))
        if expanded {
            if card.frame != detail { card.setFrame(detail, display: true) }
            if !card.isVisible { card.orderFrontRegardless() }
        } else if card.isVisible { card.orderOut(nil) }
    }
}
