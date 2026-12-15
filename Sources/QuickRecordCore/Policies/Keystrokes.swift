import Foundation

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
/// cap, and only the most recent ones are kept so the row fits on the screen.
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
}
