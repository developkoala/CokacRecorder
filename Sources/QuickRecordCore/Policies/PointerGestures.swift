import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Names shown next to the cursor for each mouse and trackpad gesture (the user's
/// decision, 2026-12-17: every gesture, not only clicks and drags). In English, like
/// Click / Drag / Drop, so a video reads the same whatever the Mac's language.
public enum PointerLabels {
    /// A button going down. `buttonNumber` is NSEvent's: 0 left, 1 right, 2 middle,
    /// 3 and 4 the side buttons most mice use for Back and Forward.
    public static func press(buttonNumber: Int, clickCount: Int) -> String {
        let base: String
        switch buttonNumber {
        case 0: base = "Click"
        case 1: base = "Right Click"
        case 2: base = "Middle Click"
        case 3: return "Back"
        case 4: return "Forward"
        default: base = "Button \(buttonNumber + 1)"
        }
        switch clickCount {
        case 2: return "Double " + base
        case 3...: return "Triple " + base
        default: return base
        }
    }

    public static func zoom(magnification: Double) -> String {
        magnification >= 0 ? "Zoom In" : "Zoom Out"
    }

    /// NSEvent's rotation is in degrees, positive counter-clockwise.
    public static func rotate(degrees: Double) -> String {
        degrees >= 0 ? "Rotate ↺" : "Rotate ↻"
    }

    public static let smartZoom = "Smart Zoom"
    public static let swipe = "Swipe"
    public static let forceClick = "Force Click"
}

/// Which way the content scrolls, from NSEvent's scrollingDeltaX and scrollingDeltaY.
/// Those already follow the natural-scrolling setting: a positive Y moves the content
/// down, which is scrolling toward the top.
public enum ScrollDirection: Equatable, Sendable {
    case up, down, left, right

    /// Nil for an event that moves nothing (the end of a gesture).
    public init?(deltaX: Double, deltaY: Double) {
        if deltaX == 0 && deltaY == 0 { return nil }
        if abs(deltaY) >= abs(deltaX) {
            self = deltaY > 0 ? .up : .down
        } else {
            self = deltaX > 0 ? .left : .right
        }
    }

    public var label: String {
        switch self {
        case .up: return "Scroll ↑"
        case .down: return "Scroll ↓"
        case .left: return "Scroll ←"
        case .right: return "Scroll →"
        }
    }

    /// The SF Symbol drawn in the badge under the cursor.
    public var symbolName: String {
        switch self {
        case .up: return "arrow.up"
        case .down: return "arrow.down"
        case .left: return "arrow.left"
        case .right: return "arrow.right"
        }
    }

    /// One step in the scroll's direction, in a bottom-left-origin space (AppKit).
    public var unit: CGPoint {
        switch self {
        case .up: return CGPoint(x: 0, y: 1)
        case .down: return CGPoint(x: 0, y: -1)
        case .left: return CGPoint(x: -1, y: 0)
        case .right: return CGPoint(x: 1, y: 0)
        }
    }
}

/// The geometry of the drag trail: a smooth curve through the pointer's positions and a
/// comet-like ribbon, wide at the cursor and narrowing to a point at its tail.
public enum TrailGeometry {
    /// Keeps a point only once it is at least `minDistance` from the last one kept, so a
    /// slow drag does not pile up points; the last point is always kept.
    public static func thinned(_ points: [CGPoint], minDistance: CGFloat) -> [CGPoint] {
        guard var last = points.first else { return [] }
        var kept = [last]
        for point in points.dropFirst() where distance(point, last) >= minDistance {
            kept.append(point)
            last = point
        }
        if let end = points.last, kept.last != end {
            if kept.count > 1 { kept[kept.count - 1] = end } else { kept.append(end) }
        }
        return kept
    }

    /// A Catmull-Rom curve through every point, sampled `samples` times per segment. The
    /// curve passes through the points themselves, so it starts and ends where they do.
    public static func smoothed(_ points: [CGPoint], samples: Int = 4) -> [CGPoint] {
        guard points.count > 2, samples > 1 else { return points }
        var result: [CGPoint] = [points[0]]
        for i in 0..<(points.count - 1) {
            let p0 = points[max(i - 1, 0)]
            let p1 = points[i]
            let p2 = points[i + 1]
            let p3 = points[min(i + 2, points.count - 1)]
            for s in 1...samples {
                let t = CGFloat(s) / CGFloat(samples)
                let t2 = t * t, t3 = t2 * t
                func axis(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) -> CGFloat {
                    0.5 * ((2 * b) + (-a + c) * t + (2 * a - 5 * b + 4 * c - d) * t2 + (-a + 3 * b - 3 * c + d) * t3)
                }
                result.append(CGPoint(x: axis(p0.x, p1.x, p2.x, p3.x), y: axis(p0.y, p1.y, p2.y, p3.y)))
            }
        }
        return result
    }

    /// The outline of a ribbon along `points`, as a closed polygon: one side from tail to
    /// head, then the other back. Its width grows from `tailWidth` at the first point to
    /// `headWidth` at the last. Empty for fewer than two distinct points.
    public static func taperedOutline(_ points: [CGPoint], tailWidth: CGFloat, headWidth: CGFloat) -> [CGPoint] {
        guard points.count >= 2 else { return [] }
        var left: [CGPoint] = []
        var right: [CGPoint] = []
        let last = CGFloat(points.count - 1)
        for (i, point) in points.enumerated() {
            let before = points[max(i - 1, 0)]
            let after = points[min(i + 1, points.count - 1)]
            var dx = after.x - before.x, dy = after.y - before.y
            let length = (dx * dx + dy * dy).squareRoot()
            guard length > 0 else { continue }
            dx /= length
            dy /= length
            let half = (tailWidth + (headWidth - tailWidth) * CGFloat(i) / last) / 2
            left.append(CGPoint(x: point.x - dy * half, y: point.y + dx * half))
            right.append(CGPoint(x: point.x + dy * half, y: point.y - dx * half))
        }
        guard left.count >= 2 else { return [] }
        return left + right.reversed()
    }

    /// The unit direction the pointer was moving at the end: from the last point back to
    /// the first one at least `lookBack` away. Nil when it hardly moved.
    public static func endDirection(_ points: [CGPoint], lookBack: CGFloat) -> CGPoint? {
        guard let end = points.last else { return nil }
        guard let from = points.dropLast().last(where: { distance($0, end) >= lookBack })
            ?? points.first, distance(from, end) > 0.5 else { return nil }
        let d = distance(from, end)
        return CGPoint(x: (end.x - from.x) / d, y: (end.y - from.y) / d)
    }

    public static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = a.x - b.x, dy = a.y - b.y
        return (dx * dx + dy * dy).squareRoot()
    }
}
