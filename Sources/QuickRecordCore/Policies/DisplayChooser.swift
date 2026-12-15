import Foundation

/// A display in AppKit global coordinates (points, origin at the bottom left
/// of the primary display), as `NSScreen.frame` and `NSEvent.mouseLocation` use.
public struct DisplayInfo: Equatable, Sendable {
    public var id: UInt32
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var backingScale: Double

    public init(id: UInt32, x: Double, y: Double, width: Double, height: Double, backingScale: Double) {
        self.id = id
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.backingScale = backingScale
    }

    public func contains(x px: Double, y py: Double) -> Bool {
        px >= x && px < x + width && py >= y && py < y + height
    }

    public func distanceSquared(x px: Double, y py: Double) -> Double {
        let dx = max(x - px, 0, px - (x + width))
        let dy = max(y - py, 0, py - (y + height))
        return dx * dx + dy * dy
    }

    public var pixelSize: PixelSize {
        PixelSize(width: Int((width * backingScale).rounded()), height: Int((height * backingScale).rounded()))
    }
}

/// PRD FR-03: the display under the cursor, fixed for the whole recording.
/// Fallbacks, in order: the display nearest the cursor (the cursor can sit on
/// the outer edge), then the primary display, then the first one listed.
public enum DisplayChooser {
    public static func choose(
        cursorX: Double,
        cursorY: Double,
        displays: [DisplayInfo],
        primaryID: UInt32?
    ) -> DisplayInfo? {
        guard !displays.isEmpty else { return nil }
        if let hit = displays.first(where: { $0.contains(x: cursorX, y: cursorY) }) {
            return hit
        }
        if cursorX.isFinite, cursorY.isFinite,
           let nearest = displays.min(by: {
               $0.distanceSquared(x: cursorX, y: cursorY) < $1.distanceSquared(x: cursorX, y: cursorY)
           }) {
            return nearest
        }
        if let primaryID, let primary = displays.first(where: { $0.id == primaryID }) {
            return primary
        }
        return displays.first
    }
}
