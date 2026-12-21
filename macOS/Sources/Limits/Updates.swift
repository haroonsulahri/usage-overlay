import Foundation

public struct Release: Decodable {
    let tag_name: String
    let draft: Bool
    let prerelease: Bool
    let assets: [Asset]
    struct Asset: Decodable { let name: String }
}

public enum Updates {
    public static let page = "https://github.com/haroonsulahri/usage-overlay/releases"
    public enum Result: Equatable {
        case available(String), tagged(String), current, noBuild, limited, failed
    }

    static func version(_ tag: String) -> [Int]? {
        var value = tag.lowercased()
        for prefix in ["macos-", "v"] where value.hasPrefix(prefix) {
            value.removeFirst(prefix.count)
        }
        let fields = value.split(separator: ".", omittingEmptySubsequences: false)
        guard fields.count == 3, fields.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } && Int($0) != nil }) else { return nil }
        return fields.compactMap { Int($0) }
    }

    static func compare(_ tags: [String], installed: String, fallback: Bool = false) -> Result {
        guard let local = version(installed) else { return .failed }
        let candidates = tags.compactMap { tag in version(tag).map { (tag, $0) } }
        guard let newest = candidates.max(by: { $0.1.lexicographicallyPrecedes($1.1) }) else {
            return fallback ? .limited : .noBuild
        }
        if local.lexicographicallyPrecedes(newest.1) { return fallback ? .tagged(newest.0) : .available(newest.0) }
        return fallback ? .limited : .current
    }

    public static func parse(_ data: Data, installed: String, architecture: String) throws -> Result {
        let releases = try JSONDecoder().decode([Release].self, from: data)
        let matches = releases.filter { release in
            !release.draft && !release.prerelease && release.assets.contains { asset in
                let name = asset.name.lowercased()
                return name.contains("macos") && ["zip", "dmg", "pkg"].contains((name as NSString).pathExtension)
                    && (name.contains(architecture) || name.contains("universal"))
            }
        }
        return compare(matches.map(\.tag_name), installed: installed)
    }

    public static func feed(_ data: Data, installed: String) -> Result {
        let reader = Feed()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        guard parser.parse() else { return .limited }
        return compare(reader.tags, installed: installed, fallback: true)
    }

    public static func check(installed: String) async -> Result {
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "x86_64"
        #endif
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 15
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        do {
            let url = URL(string: "https://api.github.com/repos/haroonsulahri/usage-overlay/releases?per_page=100")!
            let (data, response) = try await session.data(from: url)
            switch (response as? HTTPURLResponse)?.statusCode {
            case 200: return try parse(data, installed: installed, architecture: architecture)
            case 403, 429:
                let (xml, reply) = try await session.data(from: URL(string: page + ".atom")!)
                guard (reply as? HTTPURLResponse)?.statusCode == 200 else { return .limited }
                return feed(xml, installed: installed)
            default: return .failed
            }
        } catch { return .failed }
    }

    private final class Feed: NSObject, XMLParserDelegate {
        var tags: [String] = []
        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes: [String: String]) {
            let prefix = Updates.page + "/tag/"
            if elementName == "link", let url = attributes["href"], url.hasPrefix(prefix + "macos-v") {
                tags.append(String(url.dropFirst(prefix.count)))
            }
        }
    }
}
