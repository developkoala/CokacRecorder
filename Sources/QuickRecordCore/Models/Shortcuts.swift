import Foundation

/// What each of the app's global shortcuts does. Recording always has one; the others can
/// be turned off, and every one can be changed (the user's decision, 2026-12-17).
public enum ShortcutAction: String, CaseIterable, Sendable {
    case toggleRecording
    case openFolder
    case copyLast

    /// The `EventHotKeyID.id` each one registers under; distinct per action.
    public var hotkeyID: UInt32 {
        switch self {
        case .toggleRecording: return 1
        case .openFolder: return 2
        case .copyLast: return 3
        }
    }

    public var defaultCombo: KeyCombo {
        switch self {
        case .toggleRecording: return .defaultToggle
        case .openFolder: return .openFolder
        case .copyLast: return .copyLast
        }
    }

    /// Recording can't be turned off: it is what the app is for.
    public var canBeTurnedOff: Bool { self != .toggleRecording }

    public var title: String {
        switch self {
        case .toggleRecording: return L(ko: "녹화 시작/종료", en: "Start/stop recording", ja: "録画の開始/停止", zh: "开始/停止录制")
        case .openFolder: return L(ko: "녹화 폴더 열기", en: "Open recordings folder", ja: "録画フォルダを開く", zh: "打开录制文件夹")
        case .copyLast: return L(ko: "마지막 영상 복사", en: "Copy last video", ja: "最後の動画をコピー", zh: "复制最近的视频")
        }
    }

    /// Shown when another shortcut of the app already uses the combination.
    public var takenMessage: String {
        L(ko: "‘\(title)’에 이미 쓰는 단축키입니다.", en: "‘\(title)’ already uses this shortcut.", ja: "「\(title)」がすでに使っているショートカットです。", zh: "“\(title)”已在使用此快捷键。")
    }
}

extension AppSettings {
    public func combo(for action: ShortcutAction) -> KeyCombo {
        switch action {
        case .toggleRecording: return hotkey
        case .openFolder: return openFolderHotkey
        case .copyLast: return copyLastHotkey
        }
    }

    public mutating func setCombo(_ combo: KeyCombo, for action: ShortcutAction) {
        switch action {
        case .toggleRecording: hotkey = combo
        case .openFolder: openFolderHotkey = combo
        case .copyLast: copyLastHotkey = combo
        }
    }

    public func isEnabled(_ action: ShortcutAction) -> Bool {
        switch action {
        case .toggleRecording: return true
        case .openFolder: return openFolderHotkeyEnabled
        case .copyLast: return copyLastHotkeyEnabled
        }
    }

    public mutating func setEnabled(_ on: Bool, for action: ShortcutAction) {
        switch action {
        case .toggleRecording: break
        case .openFolder: openFolderHotkeyEnabled = on
        case .copyLast: copyLastHotkeyEnabled = on
        }
    }

    /// The other action whose shortcut is `combo`, if any. Turned-off shortcuts count too,
    /// so turning one back on never finds its combination taken.
    public func action(using combo: KeyCombo, except action: ShortcutAction) -> ShortcutAction? {
        let wanted = combo.normalized
        return ShortcutAction.allCases.first { $0 != action && self.combo(for: $0).normalized == wanted }
    }

    /// Every shortcut valid and none shared: an invalid one goes back to its default; one
    /// that repeats an earlier action's goes back to its default, and if that is taken
    /// too, it is turned off with its combination kept out of the way of the others.
    mutating func sanitizeShortcuts() {
        for action in ShortcutAction.allCases where combo(for: action).validate() != nil {
            setCombo(action.defaultCombo, for: action)
        }
        var taken = Set<KeyCombo>()
        for action in ShortcutAction.allCases {
            if taken.contains(combo(for: action).normalized) {
                setCombo(action.defaultCombo, for: action)
            }
            if taken.contains(combo(for: action).normalized) {
                // Only for openFolder or copyLast: recording comes first and is never taken.
                setEnabled(false, for: action)
            }
            taken.insert(combo(for: action).normalized)
        }
    }
}

extension KeyCombo {
    /// Only the modifiers that matter, so equal shortcuts compare equal.
    public var normalized: KeyCombo {
        KeyCombo(keyCode: keyCode, modifiers: modifiers & Modifier.all)
    }
}
