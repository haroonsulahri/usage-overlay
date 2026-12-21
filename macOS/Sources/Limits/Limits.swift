import Foundation

public enum UsageMode: String, CaseIterable {
    case remaining, used

    public static func standard(_ provider: Provider) -> Self {
        provider == .codex ? .remaining : .used
    }

    public static func key(_ provider: Provider) -> String { "display" + provider.rawValue }

    public static func selected(_ provider: Provider, defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: key(provider)).flatMap(Self.init(rawValue:)) ?? standard(provider)
    }
}

public struct Window: Decodable {
    public let usedPercent: Double
    public let windowDurationMins: Int?
    public let resetsAt: Double?

    public func displayedPercent(for provider: Provider, mode: UsageMode? = nil) -> Double {
        (mode ?? .standard(provider)) == .remaining ? 100 - usedPercent : usedPercent
    }

    public func percentage(for provider: Provider, mode: UsageMode? = nil) -> String {
        "\(Int(displayedPercent(for: provider, mode: mode).rounded()))%"
    }

    public func summary(for provider: Provider, mode: UsageMode? = nil) -> String {
        percentage(for: provider, mode: mode) + ((mode ?? .standard(provider)) == .remaining ? " remaining" : " used")
    }

    public var label: String {
        guard let minutes = windowDurationMins, minutes > 0 else { return "Limit" }
        if minutes == 10080 { return "Weekly" }
        if minutes % 1440 == 0 { return "\(minutes / 1440) days" }
        if minutes % 60 == 0 { return "\(minutes / 60)-hour" }
        return "\(minutes) min"
    }
}

private struct Bucket: Decodable {
    let limitId: String?
    let primary: Window?
    let secondary: Window?
}

private struct Response: Decodable {
    let rateLimitsByLimitId: [String: Bucket]?
    let rateLimits: Bucket?
}

public func windows(from data: Data) throws -> [Window] {
    let response = try JSONDecoder().decode(Response.self, from: data)
    guard let bucket = response.rateLimitsByLimitId?["codex"] ?? response.rateLimits,
          (bucket.limitId ?? "codex").lowercased() == "codex" else { return [] }
    return [bucket.primary, bucket.secondary].compactMap { $0 }
        .filter { (0...100).contains($0.usedPercent) }
}
