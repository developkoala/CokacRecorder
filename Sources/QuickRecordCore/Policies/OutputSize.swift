import Foundation

public struct PixelSize: Equatable, Sendable, CustomStringConvertible {
    public var width: Int
    public var height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    public var description: String { "\(width)×\(height)" }
}

/// Output frame size for a capture (PRD 5.2):
/// keeps the source aspect ratio, never upscales, never stretches or crops to 16:9,
/// and gives even dimensions as H.264 4:2:0 requires.
public enum OutputSizeCalculator {
    /// H.264 encoder limit applied even to "original", as (long edge, short edge).
    public static let h264Limit = (long: 4096, short: 2304)

    /// - Parameters:
    ///   - source: the display size in pixels (points × backing scale).
    ///   - preset: the bounding box. It follows the display's orientation,
    ///     so a portrait monitor gets a 1080×1920 box, not a 1920×1080 one.
    public static func outputSize(source: PixelSize, preset: ResolutionPreset) -> PixelSize {
        let srcW = max(source.width, 2)
        let srcH = max(source.height, 2)
        let isLandscape = srcW >= srcH
        let long = Double(isLandscape ? srcW : srcH)
        let short = Double(isLandscape ? srcH : srcW)

        var scale = 1.0
        if let box = preset.boundingBox {
            scale = min(scale, Double(box.long) / long, Double(box.short) / short)
        }
        scale = min(scale, Double(h264Limit.long) / long, Double(h264Limit.short) / short)

        let width = evenFloor(Double(srcW) * scale)
        let height = evenFloor(Double(srcH) * scale)
        return PixelSize(width: width, height: height)
    }

    private static func evenFloor(_ value: Double) -> Int {
        // Small epsilon so 1079.9999 from floating point error stays 1080.
        let n = Int((value + 1e-6).rounded(.down))
        return max(2, n - n % 2)
    }
}
