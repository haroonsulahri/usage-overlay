import Foundation
import CoreGraphics

public enum ResetClock {
    public static func text(until reset: Double, now: Double) -> String {
        let delta = ceil(reset - now)
        guard delta > 0 else { return "Awaiting reset" }
        guard delta < 315360000 else { return "Reset date unavailable" }
        let seconds = Int(delta)
        let days = seconds / 86400
        let hours = seconds / 3600 % 24
        let minutes = seconds / 60 % 60
        let prefix = days > 0 ? "\(days)d " : ""
        return "Resets in " + prefix + String(format: "%02d:%02d:%02d", hours, minutes, seconds % 60)
    }
}

public enum ScreenCoverage {
    // Window Server uses a top-left origin on the primary display.
    public static func covers(_ display: CGRect, primaryTop: CGFloat, window: CGRect) -> Bool {
        let bounds = CGRect(x: display.minX, y: primaryTop - display.maxY,
                            width: display.width, height: display.height)
        return window.contains(bounds.insetBy(dx: 1, dy: 1))
    }
}
