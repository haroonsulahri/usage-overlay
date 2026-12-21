import Foundation

// Only predefined events reach disk. No error descriptions, request data or account fields.
public final class LocalLog {
    public enum Event: String {
        case liveUpdate, launch, paused, resumed, connected, disconnected, reconnected
        case unavailable, signInRequired, timedOut, missingCLI, accessDenied, rateLimited
        case updateAvailable, current, noMacBuild, updateLimited, updateFailed
    }

    public let directory: URL
    public var file: URL { directory.appendingPathComponent("usage.log") }
    private var previous: URL { directory.appendingPathComponent("previous.log") }
    private let limit: Int
    private let manager = FileManager.default

    public init(directory: URL, limit: Int = 262144) {
        self.directory = directory
        self.limit = limit
    }

    public func append(_ event: Event, provider: Provider? = nil, milliseconds: Int? = nil) throws {
        try manager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let duration = milliseconds.map { " \($0)ms" } ?? ""
        let line = "\(Date().ISO8601Format()) \(provider?.rawValue ?? "App") \(event.rawValue)\(duration)\n"
        let data = Data(line.utf8)
        if manager.fileExists(atPath: file.path) {
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            if size + data.count > limit {
                if manager.fileExists(atPath: previous.path) { try manager.removeItem(at: previous) }
                try manager.moveItem(at: file, to: previous)
            }
        }
        if !manager.fileExists(atPath: file.path) {
            guard manager.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
    }

    public func clear() throws {
        for url in [file, previous] where manager.fileExists(atPath: url.path) {
            try manager.removeItem(at: url)
        }
    }
}
