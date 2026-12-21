import Foundation
import Limits
import Security
import SQLite3

struct AccountError: LocalizedError {
    let message: String
    var event: LocalLog.Event = .unavailable
    var errorDescription: String? { message }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum Accounts {
    private static func claudeToken() throws -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Claude Code-credentials",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status != errSecSuccess && status != errSecItemNotFound {
            throw AccountError(message: "Keychain access unavailable. Allow access and retry manually.", event: .accessDenied)
        }
        guard let data = result as? Data else {
            throw AccountError(message: "No Claude Code sign-in in the default Keychain.", event: .signInRequired)
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AccountError(message: "Unrecognized Claude Code Keychain format.")
        }
        guard let oauth = json["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String, !token.isEmpty else {
            throw AccountError(message: "Sign in with Claude Code using claude auth login, then refresh.", event: .signInRequired)
        }
        return token
    }

    private static func cursorToken() throws -> String {
        let path = NSHomeDirectory() + "/Library/Application Support/Cursor/User/globalStorage/state.vscdb"
        var db: OpaquePointer?
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement); sqlite3_close(db) }
        let query = "SELECT value FROM ItemTable WHERE key='cursorAuth/accessToken' LIMIT 1"
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_ROW, let bytes = sqlite3_column_text(statement, 0) else {
            throw AccountError(message: "Open Cursor and sign in to the editor, then refresh.", event: .signInRequired)
        }
        return String(cString: bytes).trimmingCharacters(in: CharacterSet(charactersIn: "\" ").union(.newlines))
    }

    static func read(_ provider: Provider) async throws -> [Limits.Window] {
        if provider == .codex { return try fetch() }
        let claude = provider == .claude
        let endpoint = claude ? "https://api.anthropic.com/api/oauth/usage"
            : "https://api2.cursor.sh/aiserver.v1.DashboardService/GetCurrentPeriodUsage"
        var request = URLRequest(url: URL(string: endpoint)!, timeoutInterval: 20)
        if claude {
            request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        } else {
            request.httpMethod = "POST"
            request.httpBody = Data("{}".utf8)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
        }
        let token = try claude ? claudeToken() : cursorToken()
        try Task.checkCancellation()
        guard !token.isEmpty, token.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
            throw AccountError(message: "Invalid sign-in. Sign in again and refresh.", event: .signInRequired)
        }
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: break
        case 401: throw AccountError(message: "Sign-in expired. Sign in again with \(claude ? "Claude Code" : "Cursor").", event: .signInRequired)
        case 403: throw AccountError(message: "Access denied. Check plan access and sign in again.", event: .accessDenied)
        case 429: throw AccountError(message: "Rate limited. Wait a few minutes before retrying.", event: .rateLimited)
        default: throw AccountError(message: "Usage request failed. Try again later.")
        }
        guard let rows = try? parseUsage(data, for: provider), !rows.isEmpty else {
            throw AccountError(message: "No usage percentage returned for this plan.")
        }
        return rows
    }
}
