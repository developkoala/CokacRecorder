import Carbon.HIToolbox
import Foundation
import OSLog
import QuickRecordCore

private let log = Logger(subsystem: "com.cokac.CokacRecorder", category: "Hotkey")
private let hotKeySignature: OSType = 0x5152_4543  // 'QREC'

/// A global hotkey through Carbon `RegisterEventHotKey` (PRD FR-01, 5.1).
/// It works while other apps are active and needs no Accessibility permission.
/// Each instance holds one hotkey under its own `id`; its handler passes on the others'.
@MainActor
final class HotkeyService {
    enum HotkeyError: LocalizedError {
        case invalid(KeyCombo.ValidationError)
        case alreadyInUse
        case registrationFailed(OSStatus)
        case handlerInstallFailed(OSStatus)

        var errorDescription: String? {
            switch self {
            case .invalid(let error): return error.userMessage
            case .alreadyInUse: return L(ko: "다른 앱이 이미 사용 중인 단축키입니다. 다른 조합을 지정하세요.", en: "Another app already uses this shortcut. Choose a different one.", ja: "このショートカットは別のアプリが使用しています。別の組み合わせを指定してください。", zh: "其他应用已使用此快捷键。请换一个组合。")
            case .registrationFailed(let status): return L(ko: "단축키를 등록하지 못했습니다. (오류 \(status))", en: "Couldn't register the shortcut. (error \(status))", ja: "ショートカットを登録できませんでした。（エラー \(status)）", zh: "无法注册快捷键。（错误 \(status)）")
            case .handlerInstallFailed(let status): return L(ko: "단축키 처리기를 설치하지 못했습니다. (오류 \(status))", en: "Couldn't install the shortcut handler. (error \(status))", ja: "ショートカットのハンドラを設定できませんでした。（エラー \(status)）", zh: "无法安装快捷键处理程序。（错误 \(status)）")
            }
        }
    }

    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?

    /// The `EventHotKeyID.id` this instance registers and answers to.
    let id: UInt32

    init(id: UInt32 = 1) {
        self.id = id
    }

    private(set) var current: KeyCombo?
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private var suspendedCombo: KeyCombo?
    /// Whether `register` checks the combination; kept for `resume`.
    private var validates = true

    /// Registers `combo`. If that fails the previous hotkey is registered again.
    /// - Parameter validating: checks `combo` as a recording shortcut (`KeyCombo.validate`);
    ///   off for the app's own fixed shortcuts.
    func register(_ combo: KeyCombo, validating: Bool = true) throws {
        if validating, let error = combo.validate() { throw HotkeyError.invalid(error) }
        validates = validating
        try installHandlerIfNeeded()
        let previous = current ?? suspendedCombo
        unregister()
        do {
            try registerRaw(combo)
            current = combo
            suspendedCombo = nil
            log.notice("Hotkey registered: \(combo.displayString, privacy: .public) (keyCode \(combo.keyCode, privacy: .public), modifiers \(combo.modifiers, privacy: .public))")
        } catch {
            if let previous, (try? registerRaw(previous)) != nil {
                current = previous
                suspendedCombo = nil
            }
            throw error
        }
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        hotKeyRef = nil
        current = nil
    }

    /// Releases the hotkey while the settings window records a new one,
    /// so pressing the current combination there is seen by the window.
    func suspend() {
        guard let current else { return }
        suspendedCombo = current
        unregister()
    }

    func resume() {
        guard let combo = suspendedCombo else { return }
        suspendedCombo = nil
        try? register(combo, validating: validates)
    }

    private func registerRaw(_ combo: KeyCombo) throws {
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: hotKeySignature, id: self.id)
        // Registered on (and handled at) the event dispatcher target, as the common
        // macOS hotkey libraries do (KeyboardShortcuts, HotKey, MASShortcut).
        // Exclusive: fails if another app holds the same combination, which is how
        // a conflict is detected.
        let status = RegisterEventHotKey(
            combo.keyCode,
            combo.modifiers,
            id,
            GetEventDispatcherTarget(),
            OptionBits(kEventHotKeyExclusive),
            &ref
        )
        if status != noErr { log.error("RegisterEventHotKey failed: \(status, privacy: .public)") }
        if status == OSStatus(eventHotKeyExistsErr) { throw HotkeyError.alreadyInUse }
        guard status == noErr, let ref else { throw HotkeyError.registrationFailed(status) }
        hotKeyRef = ref
    }

    private func installHandlerIfNeeded() throws {
        guard handlerRef == nil else { return }
        var specs = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        let status = InstallEventHandler(
            GetEventDispatcherTarget(),
            hotKeyEventHandler,
            specs.count,
            &specs,
            Unmanaged.passUnretained(self).toOpaque(),
            &handlerRef
        )
        guard status == noErr else {
            log.error("InstallEventHandler failed: \(status, privacy: .public)")
            throw HotkeyError.handlerInstallFailed(status)
        }
    }

    fileprivate func handle(kind: UInt32) {
        log.notice("Hotkey event: \(kind == UInt32(kEventHotKeyPressed) ? "pressed" : "released", privacy: .public)")
        if kind == UInt32(kEventHotKeyPressed) {
            onPress?()
        } else if kind == UInt32(kEventHotKeyReleased) {
            onRelease?()
        }
    }
}

/// Carbon calls event dispatcher handlers on the main thread.
private func hotKeyEventHandler(
    _ nextHandler: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID
    )
    guard status == noErr, hotKeyID.signature == hotKeySignature else { return OSStatus(eventNotHandledErr) }
    let kind = GetEventKind(event)
    let service = Unmanaged<HotkeyService>.fromOpaque(userData).takeUnretainedValue()
    // Another instance's hotkey: not handled here, so Carbon passes it to the next handler.
    let handled = MainActor.assumeIsolated { () -> Bool in
        guard hotKeyID.id == service.id else { return false }
        service.handle(kind: kind)
        return true
    }
    return handled ? noErr : OSStatus(eventNotHandledErr)
}
