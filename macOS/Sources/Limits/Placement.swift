import CoreGraphics
import Foundation

public enum Placement {
    public static func rail(_ point: CGPoint, in area: CGRect) -> CGRect {
        CGRect(x: max(area.minX, min(point.x, area.maxX - 36)),
               y: max(area.minY, min(point.y, area.maxY - 166)), width: 36, height: 166)
    }

    public static func detail(for frame: CGRect, height: CGFloat, in area: CGRect) -> CGRect {
        let x = frame.midX < area.midX ? frame.maxX + 6 : frame.minX - 266
        let y = max(area.minY, min(frame.midY - height / 2, area.maxY - height))
        return CGRect(x: x, y: y, width: 260, height: height)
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
