import AppKit
import Limits

final class WindowTracker {
    private var lastPID: pid_t?
    private var checked = Date.distantPast
    private var frame: CGRect?

    func frontWindow() -> CGRect? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              pid != ProcessInfo.processInfo.processIdentifier,
              let primary = NSScreen.screens.first else { return nil }
        if lastPID == pid, Date().timeIntervalSince(checked) < 0.18 { return frame }
        lastPID = pid
        checked = Date()
        frame = nil
        // Front-to-back window bounds only. Never request titles or screen images.
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        for info in windows {
            guard info[kCGWindowOwnerPID as String] as? pid_t == pid,
                  info[kCGWindowLayer as String] as? Int == 0,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds),
                  rect.width >= 120, rect.height >= 166 else { continue }
            frame = Placement.appFrame(rect, primaryTop: primary.frame.maxY)
            break
        }
        return frame
    }

    func shouldHide(on area: CGRect, window: CGRect?) -> Bool {
        guard let window, let screen = NSScreen.screens.first(where: { $0.visibleFrame == area }) else { return false }
        return window.contains(screen.frame.insetBy(dx: 1, dy: 1))
    }
}
