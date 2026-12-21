#if LIVE_TESTS
import AppKit
import Limits
import ServiceManagement
import UserNotifications

enum LiveCheck {
    static func log(_ line: String) {
        FileHandle.standardOutput.write(Data((line + "\n").utf8))
    }

    @MainActor static func login() async {
        let service = SMAppService.mainApp
        guard service.status == .notRegistered || service.status == .notFound else {
            log("Login already configured or unavailable. Status \(service.status.rawValue), unchanged.")
            return
        }
        do {
            try service.register()
            log("Login registered. Enabled: \(service.status == .enabled), needs approval: \(service.status == .requiresApproval)")
            try await service.unregister()
            log("Login restored: \(service.status == .notRegistered)")
        } catch { log("Login test: \(error.localizedDescription), status \(service.status.rawValue)") }
    }

    static func provider(_ provider: Provider) async {
        do {
            let rows = try await Accounts.read(provider)
            log("\(provider.rawValue): \(rows.count) usage windows, \(rows.filter { $0.resetsAt != nil }.count) reset times")
        } catch {
            log("\(provider.rawValue): " + ((error as? AccountError)?.message ?? "Connection failed"))
        }
    }

    static func notify() async {
        let center = UNUserNotificationCenter.current()
        do {
            let before = await center.notificationSettings()
            log("Initial authorization status: \(before.authorizationStatus.rawValue)")
            guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                log("Notifications: permission not granted")
                return
            }
            let title = "Usage Overlay"
            let body = "Live notification test · " + String(UUID().uuidString.prefix(6))
            let accepted: Bool = await withCheckedContinuation { continuation in
                Alerts.send(title, body) { error in continuation.resume(returning: error == nil) }
            }
            log("Notification accepted: \(accepted)")
            for _ in 0..<10 {
                try await Task.sleep(nanoseconds: 500_000_000)
                let delivered = await center.deliveredNotifications()
                if let match = delivered.first(where: { $0.request.content.body == body }) {
                    log("Notification delivery confirmed in Notification Center")
                    center.removeDeliveredNotifications(withIdentifiers: [match.request.identifier])
                    return
                }
            }
            log("Could not confirm delivery")
        } catch { log("Notifications: \(error.localizedDescription)") }
    }
}
#endif
