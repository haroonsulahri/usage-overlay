import AppKit
import Limits

extension NSScreen {
    var identifier: String {
        let number = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        return number?.stringValue ?? localizedName
    }
}

final class RailPanel: NSPanel {
    private var grab: CGPoint?
    private var moved = false
    var dragging: Bool { grab != nil }
    var onClick: (() -> Void)?
    var onDrag: (() -> Void)?
    private let prefs = UserDefaults.standard

    private var currentAnchor: CGRect?
    private var lastDisplay: String?

    func destination(at pointer: CGPoint, window: CGRect? = nil) -> (CGRect, CGRect)? {
        let screens = NSScreen.screens
        let fixed = prefs.string(forKey: "targetScreen") ?? ""
        let saved = prefs.string(forKey: "railDisplay") ?? ""
        let tracking = prefs.object(forKey: "followWindow") as? Bool ?? true
        let best = window.flatMap { Placement.bestScreen(for: $0, screens: screens.map(\.frame)) }
        let preferred = fixed.isEmpty ? nil : screens.first { $0.identifier == fixed }
        let previous = screens.first { $0.identifier == lastDisplay }
        let original = screens.first { $0.identifier == saved }
        let automatic = tracking ? (best.map { screens[$0] } ?? previous ?? original) : original
        guard let screen = preferred ?? automatic ?? screens.first(where: { $0.frame.contains(pointer) }) ?? screens.first else { return nil }
        lastDisplay = screen.identifier
        let area = screen.visibleFrame
        let anchor = Placement.anchor(tracking ? window : nil, on: area)
        currentAnchor = tracking && window != nil ? anchor : nil
        if !saved.isEmpty {
            let base = original?.visibleFrame ?? area
            let point = CGPoint(x: base.minX + prefs.double(forKey: "railX"),
                                y: base.minY + prefs.double(forKey: "railY"))
            if tracking && prefs.object(forKey: "relativeX") != nil {
                let fraction = CGPoint(x: prefs.double(forKey: "relativeX"), y: prefs.double(forKey: "relativeY"))
                return (Placement.restore(fraction, in: anchor), area)
            }
            if tracking && window != nil {
                // Migrate an existing screen position once, keeping its original fixed coordinates.
                let fraction = original == screen && anchor.contains(point)
                    ? Placement.relative(point, in: anchor) : Placement.relative(point, in: base)
                saveFraction(fraction)
                return (Placement.restore(fraction, in: anchor), area)
            }
            if original != screen { return (Placement.restore(Placement.relative(point, in: base), in: area), area) }
            return (Placement.rail(point, in: area), area)
        }
        let point = CGPoint(x: prefs.bool(forKey: "left") ? anchor.minX + 6 : anchor.maxX - 42, y: anchor.midY - 83)
        return (Placement.rail(point, in: anchor), area)
    }

    private func saveFraction(_ fraction: CGPoint) {
        prefs.set(fraction.x, forKey: "relativeX")
        prefs.set(fraction.y, forKey: "relativeY")
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            grab = event.locationInWindow
            moved = false
        case .leftMouseDragged, .leftMouseUp:
            guard let offset = grab else { return super.sendEvent(event) }
            let released = event.type == .leftMouseUp
            defer { if released { grab = nil } }
            let pointer = NSEvent.mouseLocation
            let point = CGPoint(x: pointer.x - offset.x, y: pointer.y - offset.y)
            if !moved && hypot(point.x - frame.minX, point.y - frame.minY) <= 2 {
                if released { onClick?() }
                return
            }
            guard let target = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? screen else { return }
            if !moved { onDrag?() }
            moved = true
            let area = target.visibleFrame
            let rect = Placement.rail(point, in: area)
            setFrame(rect, display: true)
            if released {
                if let anchor = currentAnchor, anchor.contains(rect) {
                    saveFraction(Placement.relative(rect.origin, in: anchor))
                } else {
                    // Dropping beyond the window pins the rail at that screen position.
                    prefs.set(false, forKey: "followWindow")
                    saveFraction(Placement.relative(rect.origin, in: area))
                }
                if !(prefs.string(forKey: "targetScreen") ?? "").isEmpty {
                    prefs.set(target.identifier, forKey: "targetScreen")
                }
                prefs.set(rect.minX - area.minX, forKey: "railX")
                prefs.set(rect.minY - area.minY, forKey: "railY")
                prefs.set(target.identifier, forKey: "railDisplay")
            }
        default: super.sendEvent(event)
        }
    }
}
