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
