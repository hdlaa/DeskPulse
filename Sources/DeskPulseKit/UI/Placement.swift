import Foundation
import CoreGraphics

enum Placement {
    static func rankings(of size: CGSize, beside card: CGRect, avoiding pill: CGRect, in area: CGRect) -> CGRect {
        let left = card.minX - size.width - 7
        let right = card.maxX + 7
        let y = (card.maxY - 218 - size.height / 2).rounded()
        let xs = card.midX < area.midX ? [right, left] : [left, right]
        for x in xs {
            let rect = fit(CGRect(origin: CGPoint(x: x, y: y), size: size), in: area)
            if !rect.intersects(card) && !rect.intersects(pill) { return rect }
        }
        // In a short display the pill can be beside the main card. Stack the
        // ranking above or below it so the drag target stays accessible.
        let preferredY = pill.midY > area.midY ? pill.minY - size.height - 7 : pill.maxY + 7
        return fit(CGRect(origin: CGPoint(x: xs[0], y: preferredY), size: size), in: area)
    }

    static func fit(_ frame: CGRect, in area: CGRect) -> CGRect {
        var rect = frame
        rect.origin.x = max(area.minX, min(frame.minX, area.maxX - rect.width))
        rect.origin.y = max(area.minY, min(frame.minY, area.maxY - rect.height))
        return rect
    }

    /// Only settle on release. Dock and menu bar margins do not shrink the drag surface.
    static func restingPill(_ frame: CGRect, in screen: CGRect, avoiding cutout: CGRect?) -> CGRect {
        let fitted = fit(frame, in: screen)
        guard let cutout, fitted.intersects(cutout) else { return fitted }

        // Retreat to the closest side of the camera housing, or just below it.
        let left = fitted.offsetBy(dx: cutout.minX - fitted.maxX, dy: 0)
        let right = fitted.offsetBy(dx: cutout.maxX - fitted.minX, dy: 0)
        let below = fitted.offsetBy(dx: 0, dy: cutout.minY - fitted.maxY)
        func distance(_ rect: CGRect) -> CGFloat {
            hypot(rect.minX - frame.minX, rect.minY - frame.minY)
        }
        return [below, left, right].filter(screen.contains).min { distance($0) < distance($1) } ?? fitted
    }

    /// Ease out, travel a few points past the edge, then settle exactly on it.
    static func reboundOrigin(from start: CGPoint, to end: CGPoint, progress: CGFloat) -> CGPoint {
        let t = min(1, max(0, progress))
        let remaining = (1 - t) * (1 - t) * (1 - 2 * t)
        return CGPoint(x: end.x + (start.x - end.x) * remaining,
                       y: end.y + (start.y - end.y) * remaining)
    }

    static func card(of size: CGSize, nextTo pill: CGRect, in area: CGRect) -> CGRect {
        let gap: CGFloat = 7
        var rect = CGRect(origin: .zero, size: size)
        rect.origin.x = (pill.midX - size.width / 2).rounded()
        if pill.minY - gap - size.height >= area.minY {
            rect.origin.y = pill.minY - gap - size.height
        } else if pill.maxY + gap + size.height <= area.maxY {
            rect.origin.y = pill.maxY + gap
        } else {
            // On short displays, keep the pill accessible by placing details beside it.
            rect.origin.x = pill.midX < area.midX ? pill.maxX + gap : pill.minX - gap - size.width
            rect.origin.y = (pill.midY - size.height / 2).rounded()
        }
        return fit(rect, in: area)
    }
}
