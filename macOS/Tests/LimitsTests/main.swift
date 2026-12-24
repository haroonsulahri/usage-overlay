import CoreGraphics
import Foundation
import Limits
func checkEqual<T: Equatable>(_ a: T, _ b: T) { precondition(a == b) }
func checkTrue(_ a: Bool) { precondition(a) }
func testMainOnly() throws {
    let json = #"{"rateLimitsByLimitId":{"spark":{"primary":{"usedPercent":99}},"codex":{"primary":{"usedPercent":14,"windowDurationMins":300},"secondary":{"usedPercent":52,"windowDurationMins":10080,"resetsAt":1900000000}}}}"#
    let rows = try windows(from: Data(json.utf8))
    checkEqual(rows.map(\.usedPercent), [14, 52])
    checkEqual(rows.map(\.label), ["5-hour", "Weekly"])
    checkEqual(rows.last?.resetsAt, 1900000000)
}

func testRejectModelSpecific() throws {
    checkTrue(try windows(from: Data(#"{"rateLimits":{"limitId":"spark","primary":{"usedPercent":12}}}"#.utf8)).isEmpty)
}

func testFallback() throws {
    let json = #"{"rateLimits":{"primary":{"usedPercent":-1},"secondary":{"usedPercent":0}}}"#
    checkEqual(try windows(from: Data(json.utf8)).map(\.usedPercent), [0])
}
try testMainOnly()
try testRejectModelSpecific()
try testFallback()
print("3 parser checks passed")

func testClaude() throws {
    let data = Data(#"{"five_hour":{"utilization":35.5,"resets_at":"2026-12-20T11:00:00.000Z"},"seven_day":{"utilization":80},"seven_day_opus":{"utilization":99}}"#.utf8)
    let rows = try parseUsage(data, for: .claude)
    checkEqual(rows.map(\.usedPercent), [35.5, 80])
    checkEqual(rows.map(\.label), ["5-hour", "Weekly"])
    checkTrue(rows.first?.resetsAt != nil)
    checkTrue(try parseUsage(Data(#"{"five_hour":{"utilization":true}}"#.utf8), for: .claude).isEmpty)
}

func testCursor() throws {
    let data = Data(#"{"planUsage":{"totalPercentUsed":"62.5","used":0},"billingCycleEnd":"1900000000000"}"#.utf8)
    let rows = try parseUsage(data, for: .cursor)
    checkEqual(rows.first?.usedPercent, 62.5)
    checkEqual(rows.first?.resetsAt, 1900000000)
    let nested = Data(#"{"individualUsage":{"plan":{"used":1,"limit":4}}}"#.utf8)
    checkEqual(try parseUsage(nested, for: .cursor).first?.usedPercent, 25)
    checkTrue(try parseUsage(Data(#"{"planUsage":{"used":0,"limit":0}}"#.utf8), for: .cursor).isEmpty)
}

func testAlerts() throws {
    var tracker = Crossings()
    func sample(_ value: Int, _ reset: Int = 1000) throws -> [Int] {
        let json = #"{"planUsage":{"totalPercentUsed":\#(value)},"billingCycleEnd":\#(reset)}"#
        return tracker.update(try parseUsage(Data(json.utf8), for: .cursor), warning: 70, critical: 90).map { $0.1 }
    }
    checkEqual(try sample(68), [])
    checkEqual(try sample(70), [70])
    checkEqual(try sample(71), [])
    checkEqual(try sample(90), [90])
    checkEqual(try sample(90), [])
    checkEqual(try sample(10), [])
    checkEqual(try sample(95), [90])
    checkEqual(try sample(20), [])
    checkEqual(try sample(80, 2000), [])
}
try testClaude()
try testCursor()
try testAlerts()
checkEqual(Provider.active("com.anthropic.claudefordesktop"), .claude)
checkEqual(Provider.active("com.todesktop.230313mzl4w4u92"), .cursor)
checkEqual(Provider.active("com.openai.codex"), .codex)
checkEqual(Provider.active(nil), nil)
print("Claude, Cursor, threshold and active-app checks passed")

for used in [0, 25, 70, 90, 100] {
    let data = Data(#"{"rateLimits":{"primary":{"usedPercent":\#(used)}}}"#.utf8)
    let row = try windows(from: data)[0]
    checkEqual(row.displayedPercent(for: .codex), Double(100 - used))
    checkEqual(row.summary(for: .codex), "\(100 - used)% remaining")
    for provider in [Provider.claude, .cursor] {
        checkEqual(row.summary(for: provider), "\(used)% used")
    }
}
print("Countdown and provider display checks passed")

let area = CGRect(x: -1440, y: 25, width: 1440, height: 850)
for x in [-1500, -800, 90] {
    for y in [-10, 400, 900] {
        let frame = Placement.rail(CGPoint(x: x, y: y), in: area)
        let width = Placement.detailWidth(for: frame, window: nil, in: area)
        let detail = Placement.detail(for: frame, size: CGSize(width: width, height: 230), in: area)
        checkTrue(area.contains(frame) && area.contains(detail) && !frame.intersects(detail))
    }
}
let edge = Placement.rail(CGPoint(x: 0, y: 400), in: area)
for (window, expected) in [(500.0, 220.0), (1200, 240), (1440, 288)] {
    let bounds = CGRect(x: area.minX, y: area.minY, width: window, height: 800)
    checkEqual(Placement.detailWidth(for: edge, window: bounds, in: area), expected)
}
let wide = CGRect(x: 0, y: 0, width: 3840, height: 2000)
checkEqual(Placement.detailWidth(for: Placement.rail(.zero, in: wide), window: nil, in: wide), 300)
let small = CGRect(x: 0, y: 0, width: 260, height: 300)
for x in [0.0, 100, 260] {
    let frame = Placement.rail(CGPoint(x: x, y: 60), in: small)
    let width = Placement.detailWidth(for: frame, window: nil, in: small)
    let detail = Placement.detail(for: frame, size: CGSize(width: width, height: 900), in: small)
    checkTrue(small.contains(detail) && !frame.intersects(detail) && detail.height == 284)
}
print("Rail and detail placement checks passed")

for (delta, expected) in [(90061.0, "Resets in 1d 01:01:01"), (3600, "Resets in 01:00:00"),
                          (59.5, "Resets in 00:01:00"), (0.2, "Resets in 00:00:01"),
                          (0, "Awaiting reset"), (-1, "Awaiting reset")] {
    checkEqual(ResetClock.text(until: 1000 + delta, now: 1000), expected)
}
let mainScreen = CGRect(x: 0, y: 0, width: 1440, height: 900)
let upperScreen = CGRect(x: -500, y: 900, width: 1920, height: 1080)
checkTrue(ScreenCoverage.covers(mainScreen, primaryTop: 900, window: mainScreen))
checkTrue(!ScreenCoverage.covers(mainScreen, primaryTop: 900, window: mainScreen.insetBy(dx: 0, dy: 24)))
checkTrue(!ScreenCoverage.covers(upperScreen, primaryTop: 900, window: mainScreen))
checkTrue(ScreenCoverage.covers(upperScreen, primaryTop: 900, window: CGRect(x: -500, y: -1080, width: 1920, height: 1080)))
print("Countdown rollovers and fullscreen geometry passed")

func testReleaseChecks() throws {
    let releases = Data("""
    [
      {"tag_name":"v1.1.0","draft":false,"prerelease":false,"assets":[{"name":"overlay-win-x64.zip"}]},
      {"tag_name":"v2.0.0","draft":false,"prerelease":true,"assets":[{"name":"overlay-macos-arm64.zip"}]},
      {"tag_name":"v1.0.0","draft":true,"prerelease":false,"assets":[{"name":"overlay-macos-arm64.zip"}]},
      {"tag_name":"macos-v0.10.0","draft":false,"prerelease":false,"assets":[{"name":"Usage-Overlay-macOS-arm64.zip"}]},
      {"tag_name":"v0.9.0","draft":false,"prerelease":false,"assets":[{"name":"overlay-macos-arm64.dmg"}]}
    ]
    """.utf8)
    checkEqual(try Updates.parse(releases, installed: "0.4.0", architecture: "arm64"), .available("macos-v0.10.0"))
    checkEqual(try Updates.parse(releases, installed: "0.10.0", architecture: "arm64"), .current)
    checkEqual(try Updates.parse(releases, installed: "0.4.0", architecture: "x86_64"), .noBuild)
    let atom = Data("<feed><link href=\"\(Updates.page)/tag/v0.9.0\"/></feed>".utf8)
    checkEqual(Updates.feed(atom, installed: "0.4.0"), .limited)
    let mac = Data("<feed><link href=\"\(Updates.page)/tag/macos-v0.9.0\"/></feed>".utf8)
    checkEqual(Updates.feed(mac, installed: "0.4.0"), .tagged("macos-v0.9.0"))
}

func testLocalLog() throws {
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: folder) }
    let log = LocalLog(directory: folder, limit: 120)
    for _ in 0..<12 { try log.append(.connected, provider: .codex, milliseconds: 500) }
    checkEqual(try fm.contentsOfDirectory(atPath: folder.path).sorted(), ["previous.log", "usage.log"])
    checkTrue(try String(contentsOf: log.file, encoding: .utf8).contains("Codex connected 500ms"))
    checkTrue(try Data(contentsOf: log.file).count <= 120)
    checkEqual(try fm.attributesOfItem(atPath: log.file.path)[.posixPermissions] as? Int, 0o600)
    let keep = folder.appendingPathComponent("unrelated.txt")
    try Data().write(to: keep)
    try log.clear()
    checkEqual(try fm.contentsOfDirectory(atPath: folder.path), ["unrelated.txt"])
}
try testReleaseChecks()
try testLocalLog()
print("Release filtering, fallback, log rotation, permissions and clear passed")

func testTracking() {
    let left = CGRect(x: -1920, y: 100, width: 1920, height: 1080)
    let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let above = CGRect(x: 0, y: 900, width: 1440, height: 900)
    let screens = [primary, left, above]
    let first = CGRect(x: -750, y: 200, width: 900, height: 550)
    checkEqual(Placement.bestScreen(for: first, screens: screens), 1)
    checkEqual(Placement.bestScreen(for: first.offsetBy(dx: 700, dy: 0), screens: screens), 0)
    checkEqual(Placement.bestScreen(for: first, screens: [primary]), 0)
    checkEqual(Placement.bestScreen(for: left, screens: [primary]), nil)
    checkEqual(Placement.appFrame(CGRect(x: 0, y: -900, width: 1440, height: 900), primaryTop: 900), above)
    let visible = Placement.anchor(first, on: left)
    checkEqual(visible.width, 750)
    let fraction = Placement.relative(CGPoint(x: -393, y: 392), in: visible)
    checkEqual(fraction, CGPoint(x: 0.5, y: 0.5))
    let newFrame = Placement.restore(fraction, in: above)
    checkEqual(newFrame.midX, above.midX)
    checkEqual(newFrame.midY, above.midY)
    checkTrue(above.contains(Placement.detail(for: newFrame, size: CGSize(width: 260, height: 250), in: above)))
}

func testStream() throws {
    let server = Process()
    server.executableURL = URL(fileURLWithPath: "/bin/sh")
    server.arguments = ["-c", #"""
    read -r initialize
    echo '{"id":1,"result":{}}'
    read -r initialized
    read -r initial
    echo '{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":10}}}}'
    echo '{"method":"account/rateLimits/updated","params":{"rateLimits":{"primary":{"usedPercent":99}}}}'
    read -r updated
    echo '{"id":3,"result":{"rateLimits":{"primary":{"usedPercent":20}}}}'
    read -r manual
    echo '{"method":"account/updated","params":{}}'
    echo '{"id":4,"result":{"rateLimits":{"primary":{"usedPercent":88}}}}'
    read -r newAccount
    echo '{"id":5,"result":{"rateLimits":{"primary":{"usedPercent":30}}}}'
    read -r done
    """#]
    let session = CodexSession()
    var readings = [Int]()
    var triggered = [Bool]()
    var invalidated = false
    try session.run(server: server) { event in
        switch event {
        case .checking: break
        case .invalidated: invalidated = true
        case .reading(let rows, _, let notification):
            readings.append(Int(rows[0].usedPercent))
            triggered.append(notification)
            if readings.count == 2 { session.refresh() }
            if readings.count == 3 { session.stop() }
        }
    }
    checkEqual(readings, [10, 20, 30])
    checkEqual(triggered, [false, true, true])
    checkTrue(invalidated)
}
testTracking()
try testStream()
print("Window tracking, multi-display geometry, live events and stale response rejection passed")

func testAppearance() throws {
    let data = Data(#"{"rateLimits":{"primary":{"usedPercent":23}}}"#.utf8)
    let row = try windows(from: data)[0]
    let name = "usage-test-" + UUID().uuidString
    let prefs = UserDefaults(suiteName: name)!
    defer { prefs.removePersistentDomain(forName: name) }
    for provider in Provider.allCases {
        checkEqual(UsageMode.selected(provider, defaults: prefs), provider == .codex ? .remaining : .used)
        for mode in UsageMode.allCases {
            prefs.set(mode.rawValue, forKey: UsageMode.key(provider))
            let choice = UsageMode.selected(provider, defaults: prefs)
            checkEqual(choice, mode)
            checkEqual(row.summary(for: provider, mode: choice), mode == .remaining ? "77% remaining" : "23% used")
        }
    }
    checkEqual(Provider.others(excluding: .codex, claude: false, cursor: false), [])
    checkEqual(Provider.others(excluding: .codex, claude: true, cursor: true), [.claude, .cursor])
    checkEqual(Provider.others(excluding: .cursor, claude: true, cursor: true), [.codex, .claude])
    checkEqual(Provider.others(excluding: .claude, claude: true, cursor: false), [.codex])
}
try testAppearance()
print("Percentage preferences and secondary provider filtering passed")
