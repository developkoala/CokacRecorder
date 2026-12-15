import Foundation
#if canImport(CoreGraphics)
// CGRect's minX, maxX, midX, minY, maxY come from CoreGraphics on macOS
// (on Linux, Foundation has them).
import CoreGraphics
#endif

/// One key press as shown on screen.
public enum KeystrokeToken: Equatable, Sendable {
    /// Typed text: consecutive printable keys without ⌘ ⌃ ⌥ join into one run.
    case text(String)
    /// A shortcut or a special key, shown on its own cap: "⌘C", "⇧⌘4", "↩", "⌫", "F5".
    case key(String)
}

public enum KeystrokeFormatter {
    /// Keys shown by name even when typed without modifiers.
    static let namedKeys: Set<UInt32> = [
        0x24, 0x4C,             // Return, keypad Enter
        0x30,                   // Tab
        0x33, 0x75,             // Delete, Forward Delete
        0x35,                   // Escape
        0x73, 0x77, 0x74, 0x79, // Home, End, Page Up, Page Down
        0x7B, 0x7C, 0x7D, 0x7E, // arrows
    ]

    /// - Parameters:
    ///   - keyCode: the virtual key code (`kVK_*`).
    ///   - modifiers: Carbon modifier flags, as `KeyCombo.Modifier`.
    ///   - characters: what the key typed with the current keyboard layout, if anything.
    public static func token(keyCode: UInt32, modifiers: UInt32, characters: String?) -> KeystrokeToken {
        let combo = KeyCombo(keyCode: keyCode, modifiers: modifiers)
        // With ⌘, ⌃ or ⌥ it is a shortcut: show the layout-independent key name.
        if combo.hasCommand || combo.hasControl || combo.hasOption {
            return .key(combo.displayString)
        }
        if namedKeys.contains(keyCode) || combo.isFunctionKey {
            return .key(combo.displayString)
        }
        if let characters, !characters.isEmpty, characters.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) {
            return .text(characters)
        }
        return .key(combo.displayString)
    }
}

/// The row of keys on screen: typed text joins into one run, every other key is its own
/// cap, and only the most recent ones are kept so the row fits on the screen (`fit`).
public struct KeystrokeStrip: Equatable, Sendable {
    public private(set) var tokens: [KeystrokeToken] = []
    public let maxTokens: Int
    public let maxTextLength: Int

    public init(maxTokens: Int = 8, maxTextLength: Int = 32) {
        self.maxTokens = maxTokens
        self.maxTextLength = maxTextLength
    }

    public mutating func add(_ token: KeystrokeToken) {
        if case .text(let typed) = token, case .text(let previous)? = tokens.last {
            tokens[tokens.count - 1] = .text(String((previous + typed).suffix(maxTextLength)))
        } else if case .text(let typed) = token {
            tokens.append(.text(String(typed.suffix(maxTextLength))))
        } else {
            tokens.append(token)
        }
        if tokens.count > maxTokens {
            tokens.removeFirst(tokens.count - maxTokens)
        }
    }

    public mutating func clear() {
        tokens.removeAll()
    }

    /// Makes the row fit `maxWidth`, never wider (the user's decision, 2026-12-15): the
    /// oldest tokens go first; if the one left is still too wide, its oldest characters go.
    /// - Parameter width: the row's width with the given tokens.
    public mutating func fit(maxWidth: CGFloat, width: ([KeystrokeToken]) -> CGFloat) {
        while tokens.count > 1, width(tokens) > maxWidth {
            tokens.removeFirst()
        }
        while let only = tokens.first, width(tokens) > maxWidth {
            let shorter: KeystrokeToken
            switch only {
            case .text(let typed): shorter = .text(String(typed.dropFirst()))
            case .key(let name): shorter = .key(String(name.dropFirst()))
            }
            switch shorter {
            case .text(let rest), .key(let rest):
                tokens = rest.isEmpty ? [] : [shorter]
            }
        }
    }
}

/// Where the row of keys sits on the recorded display, in steps along each axis:
/// horizontal 0 is the left edge, `steps` the right edge; vertical 0 is the bottom,
/// `steps` the very top of the display, over the menu bar. `steps` is even, so the middle step centres
/// the row.
public struct KeystrokePosition: Codable, Equatable, Hashable, Sendable {
    /// 20 steps per axis (the user's decision, 2026-12-15): 21 places, from 0 to 20.
    public static let steps = 20
    /// Bottom centre, where the row was before it could be moved.
    public static let bottomCenter = KeystrokePosition(horizontal: steps / 2, vertical: 0)

    public var horizontal: Int
    public var vertical: Int

    public init(horizontal: Int, vertical: Int) {
        self.horizontal = horizontal
        self.vertical = vertical
    }

    /// Steps outside 0...steps (an edited file) brought back in range.
    public func clamped() -> KeystrokePosition {
        KeystrokePosition(horizontal: min(max(horizontal, 0), Self.steps),
                          vertical: min(max(vertical, 0), Self.steps))
    }

    /// Space between the row and the bottom edge at vertical 0, as the row has always had.
    public static let bottomMargin: CGFloat = 72
    /// Space between the row and the top edge at the top step: none, so the top step is
    /// the very top of the display, over the menu bar (the user's decision, 2026-12-15).
    public static let topMargin: CGFloat = 0
    /// Space between the row and the left or right edge at the outer steps.
    public static let sideMargin: CGFloat = 40

    /// The row's lower-left corner, in a bottom-left-origin space (AppKit, Core Animation).
    /// Each step moves the row by an equal share of the room left between the margins.
    /// - Parameters:
    ///   - rowSize: the row's size.
    ///   - bounds: the display, in the overlay's coordinates.
    /// A row wider than the room starts at the left edge; one taller sits at the bottom margin.
    public func rowOrigin(rowSize: CGSize, in bounds: CGRect) -> CGPoint {
        let p = clamped()
        let left = bounds.minX + Self.sideMargin
        let right = bounds.maxX - Self.sideMargin - rowSize.width
        let bottom = bounds.minY + Self.bottomMargin
        let top = bounds.maxY - Self.topMargin - rowSize.height
        let fx = CGFloat(p.horizontal) / CGFloat(Self.steps)
        let fy = CGFloat(p.vertical) / CGFloat(Self.steps)
        let x = left + (right - left) * fx
        let y = bottom + max(0, top - bottom) * fy
        return CGPoint(x: max(bounds.minX, x), y: y)
    }
}
