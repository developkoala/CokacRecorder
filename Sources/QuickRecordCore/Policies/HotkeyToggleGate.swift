import Foundation

/// Turns raw hotkey press/release events into toggles (PRD 5.1): a press while the key
/// is still held (auto-repeat) is dropped. Decided by the press and release events
/// only — no timing. Presses during start or finalize are ignored by the coordinator,
/// which knows the recording state.
public struct HotkeyToggleGate: Sendable {
    private var isHeld = false

    public init() {}

    /// Returns true when this press should toggle recording.
    public mutating func keyDown() -> Bool {
        if isHeld { return false }
        isHeld = true
        return true
    }

    public mutating func keyUp() {
        isHeld = false
    }

    /// Forget a held key after the hotkey is registered again: its release is never delivered.
    public mutating func reset() {
        isHeld = false
    }
}
