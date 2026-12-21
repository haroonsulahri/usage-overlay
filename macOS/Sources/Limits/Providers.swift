import Foundation

public enum Provider: String, CaseIterable, Identifiable {
    case codex = "Codex", claude = "Claude", cursor = "Cursor"
    public var id: String { rawValue }
    public var preference: String { "enable" + rawValue }
    public static func others(excluding active: Provider, claude: Bool, cursor: Bool) -> [Provider] {
        allCases.filter { $0 != active && ($0 == .codex || ($0 == .claude ? claude : cursor)) }
    }
    public static func active(_ id: String?) -> Provider? {
        switch id?.lowercased() {
        case "com.openai.codex": return .codex
        case "com.anthropic.claudefordesktop": return .claude
        case "com.todesktop.230313mzl4w4u92", "com.cursor.cursor": return .cursor
        default: return nil
        }
    }
}

private typealias Object = [String: Any]

private func number(_ field: Any?) -> Double? {
    if let value = field as? NSNumber, CFGetTypeID(value) == CFBooleanGetTypeID() { return nil }
    let value = (field as? NSNumber)?.doubleValue ?? (field as? String).flatMap(Double.init)
    return value?.isFinite == true ? value : nil
}

private func timestamp(_ field: Any?) -> Double? {
    if let seconds = number(field), seconds > 0 {
        return seconds > 1e11 ? seconds / 1000 : seconds
    }
    guard let string = field as? String else { return nil }
    let format = ISO8601DateFormatter()
    if let date = format.date(from: string) { return date.timeIntervalSince1970 }
    format.formatOptions.insert(.withFractionalSeconds)
    return format.date(from: string)?.timeIntervalSince1970
}

public func parseUsage(_ data: Data, for provider: Provider) throws -> [Window] {
    if provider == .codex { return try windows(from: data) }
    guard let root = try JSONSerialization.jsonObject(with: data) as? Object else { return [] }
    if provider == .claude {
        return [("five_hour", 300), ("seven_day", 10080)].compactMap { key, minutes in
            guard let row = root[key] as? Object, let used = number(row["utilization"]), used >= 0 else { return nil }
            return Window(usedPercent: min(100, used), windowDurationMins: minutes, resetsAt: timestamp(row["resets_at"]))
        }
    }
    let individual = root["individualUsage"] as? Object
    guard let plan = root["planUsage"] as? Object ?? individual?["plan"] as? Object else { return [] }
    var percent = number(plan["totalPercentUsed"])
    if percent == nil, let used = number(plan["used"]), let limit = number(plan["limit"]), limit > 0 {
        percent = used / limit * 100
    }
    guard let percent, percent.isFinite, percent >= 0 else { return [] }
    return [Window(usedPercent: min(100, percent), windowDurationMins: nil, resetsAt: timestamp(root["billingCycleEnd"]))]
}

public struct Crossings {
    private var previous: [String: Double] = [:]
    public init() {}
    public mutating func update(_ rows: [Window], warning: Int, critical: Int) -> [(Window, Int)] {
        var next: [String: Double] = [:]
        defer { previous = next }
        return rows.compactMap { row in
            let key = String(row.windowDurationMins ?? 0) + "-" + String(row.resetsAt ?? 0)
            next[key] = row.usedPercent
            guard let last = previous[key],
                  let threshold = [critical, warning].first(where: { last < Double($0) && row.usedPercent >= Double($0) })
            else { return nil }
            return (row, threshold)
        }
    }
}
