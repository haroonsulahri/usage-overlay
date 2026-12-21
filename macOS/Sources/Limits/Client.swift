import Foundation

public enum Failure: String, Error {
    case missing = "Install Codex CLI or the ChatGPT desktop app, then retry."
    case connection = "Couldn’t reach Codex. Check your connection and retry."
    case account = "Usage unavailable. Check your plan and run codex login if signed out."
    case timeout = "Codex took too long to respond. Retry in a moment."
}

private func makeServer() throws -> Process {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    let options = [
        home + "/.local/bin/codex", "/opt/homebrew/bin/codex", "/usr/local/bin/codex",
        "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex",
        "/Applications/Codex.app/Contents/Resources/codex"
    ]
    guard let path = options.first(where: FileManager.default.isExecutableFile) else { throw Failure.missing }
    let child = Process()
    child.executableURL = URL(fileURLWithPath: path)
    child.arguments = ["app-server", "--stdio"]
    var env = ProcessInfo.processInfo.environment
    env["PATH"] = (env["PATH"] ?? "") + ":/opt/homebrew/bin:/usr/local/bin"
    child.environment = env
    child.standardError = FileHandle.nullDevice
    return child
}

public enum CodexEvent {
    case invalidated
    case checking
    case reading([Window], milliseconds: Int, triggered: Bool)
}

// One reader owns both pipes. Controls are coalesced so a slow request never
// accumulates a backlog of timers, menu clicks or server notifications.
public final class CodexSession {
    private let lock = NSLock()
    private var stopped = false
    private var requested = false
    public init() {}
    public func stop() { lock.withLock { stopped = true } }
    public func refresh() { lock.withLock { requested = true } }

    public func run(server: Process? = nil, receive: (CodexEvent) -> Void) throws {
        let child = try server ?? makeServer()
        let input = Pipe(), output = Pipe()
        child.standardInput = input
        child.standardOutput = output
        guard !lock.withLock({ stopped }) else { return }
        try child.run()
        defer {
            try? input.fileHandleForWriting.close()
            if child.isRunning { child.terminate() }
        }
        func send(_ line: String) throws {
            try input.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8))
        }
        let reader = output.fileHandleForReading
        var buffer = Data()
        var pending: Int? = 1
        var sequence = 1
        var started = Date()
        var triggered = false
        var changed = false
        var ready = false
        var earliest = Date.distantPast
        try send(#"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"usage_overlay","version":"0.6.0"}}}"#)
        while !lock.withLock({ stopped }) {
            try Task.checkCancellation()
            if pending != nil && Date().timeIntervalSince(started) > 30 { throw Failure.timeout }
            if ready && pending == nil && Date() >= earliest {
                let manual = lock.withLock { let flag = requested; requested = false; return flag }
                if manual || changed {
                    sequence += 1
                    pending = sequence
                    triggered = changed
                    changed = false
                    started = Date()
                    earliest = started.addingTimeInterval(0.5)
                    receive(.checking)
                    try send(#"{"id":\#(sequence),"method":"account/rateLimits/read","params":{}}"#)
                }
            }
            var event = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
            guard poll(&event, 1, 250) > 0 else { continue }
            let chunk = reader.availableData
            guard !chunk.isEmpty else { throw Failure.connection }
            buffer.append(chunk)
            guard buffer.count < 4_194_304 else { throw Failure.connection }
            while let end = buffer.firstIndex(of: 10) {
                let line = buffer[..<end]
                buffer.removeSubrange(...end)
                guard !line.isEmpty, let message = try JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
                if let method = message["method"] as? String {
                    if method == "account/updated" {
                        receive(.invalidated)
                        if ready { pending = nil }
                        changed = true
                    } else if method == "account/rateLimits/updated" {
                        // Re-read the main bucket instead of trusting an uncorrelated payload.
                        changed = true
                    }
                    continue
                }
                guard let id = message["id"] as? Int, id == pending else { continue }
                pending = nil
                guard let result = message["result"] as? [String: Any] else {
                    throw id == 1 ? Failure.connection : Failure.account
                }
                if id == 1 {
                    try send(#"{"method":"initialized","params":{}}"#)
                    ready = true
                    refresh()
                } else {
                    let rows = try windows(from: JSONSerialization.data(withJSONObject: result))
                    guard !rows.isEmpty else { throw Failure.account }
                    receive(.reading(rows, milliseconds: max(0, Int(Date().timeIntervalSince(started) * 1000)), triggered: triggered))
                }
            }
        }
    }
}

public func fetch() throws -> [Window] {
    let session = CodexSession()
    var result: [Window] = []
    try session.run { event in
        if case .reading(let rows, _, _) = event {
            result = rows
            session.stop()
        }
    }
    return result
}
