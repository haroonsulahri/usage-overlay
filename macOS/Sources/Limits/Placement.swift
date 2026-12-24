import CoreGraphics
import Foundation

public enum Placement {
    public static func rail(_ point: CGPoint, in area: CGRect) -> CGRect {
        CGRect(x: max(area.minX, min(point.x, area.maxX - 36)),
               y: max(area.minY, min(point.y, area.maxY - 166)), width: 36, height: 166)
    }

    private static let gap: CGFloat = 6
    private static let margin: CGFloat = 8

    private static func side(of frame: CGRect, in area: CGRect) -> (right: Bool, room: CGFloat) {
        let left = frame.minX - area.minX - gap - margin
        let right = area.maxX - frame.maxX - gap - margin
        return right > left ? (true, right) : (false, left)
    }

    /// Scales the card with the tracked window, within readable limits and the space beside the rail.
    public static func detailWidth(for frame: CGRect, window: CGRect?, in area: CGRect) -> CGFloat {
        let scaled = (anchor(window, on: area).width * 0.2).rounded()
        return max(0, min(max(220, min(scaled, 300)), side(of: frame, in: area).room))
    }

    public static func detailHeight(in area: CGRect) -> CGFloat { max(0, area.height - margin * 2) }

    public static func detail(for frame: CGRect, size: CGSize, in area: CGRect) -> CGRect {
        let height = min(size.height.rounded(.up), detailHeight(in: area))
        let x = side(of: frame, in: area).right ? frame.maxX + gap : frame.minX - gap - size.width
        let y = max(area.minY + margin, min(frame.midY - height / 2, area.maxY - margin - height))
        // Whole points match the frame AppKit applies, so an idle card is never repositioned.
        return CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: height)
    }
}

extension Placement {
    public static func appFrame(_ bounds: CGRect, primaryTop: CGFloat) -> CGRect {
        CGRect(x: bounds.minX, y: primaryTop - bounds.maxY, width: bounds.width, height: bounds.height)
    }

    public static func bestScreen(for window: CGRect, screens: [CGRect]) -> Int? {
        var largest: CGFloat = 0
        var result: Int?
        for (index, screen) in screens.enumerated() {
            let part = screen.intersection(window)
            if !part.isNull && part.width * part.height > largest {
                largest = part.width * part.height
                result = index
            }
        }
        return result
    }

    public static func anchor(_ window: CGRect?, on screen: CGRect) -> CGRect {
        guard let window else { return screen }
        let visible = screen.intersection(window)
        return visible.width >= 48 && visible.height >= 166 ? visible : screen
    }

    public static func relative(_ point: CGPoint, in area: CGRect) -> CGPoint {
        let origin = rail(point, in: area).origin
        return CGPoint(x: (origin.x - area.minX) / max(1, area.width - 36),
                       y: (origin.y - area.minY) / max(1, area.height - 166))
    }

    public static func restore(_ fraction: CGPoint, in area: CGRect) -> CGRect {
        rail(CGPoint(x: area.minX + fraction.x * (area.width - 36),
                     y: area.minY + fraction.y * (area.height - 166)), in: area)
    }
}
