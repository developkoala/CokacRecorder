import AppKit
import QuickRecordCore

/// The menus in the menu bar while one of CokacRecorder's windows is in front.
///
/// A menu bar app (.accessory) never shows a main menu, so the app had none: with the
/// settings window in front, the menu bar had nothing of CokacRecorder's to show, and
/// ⌘Q, ⌘W, ⌘C and ⌘V had no menu item to go to. While a window is open the app is a
/// regular one (`AppDelegate.bringForward`), and these menus are what it shows.
///
/// Standard items have no target, so they go to the first responder or to NSApp:
/// Quit goes through `applicationShouldTerminate` like the status menu's Quit.
@MainActor
enum MainMenu {
    static func make(openSettings: Selector, target: AnyObject) -> NSMenu {
        let main = NSMenu()
        main.addItem(submenu(appMenu(openSettings: openSettings, target: target), title: "CokacRecorder"))
        main.addItem(submenu(editMenu(), title: L(ko: "편집", en: "Edit", ja: "編集", zh: "编辑")))
        let window = windowMenu()
        main.addItem(submenu(window, title: window.title))
        NSApp.windowsMenu = window
        return main
    }

    private static func appMenu(openSettings: Selector, target: AnyObject) -> NSMenu {
        let menu = NSMenu(title: "CokacRecorder")
        menu.addItem(item(L(ko: "CokacRecorder에 관하여", en: "About CokacRecorder", ja: "CokacRecorderについて", zh: "关于 CokacRecorder"),
                          #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""))
        menu.addItem(.separator())
        let settings = item(L(ko: "설정…", en: "Settings…", ja: "設定…", zh: "设置…"), openSettings, ",")
        settings.target = target
        menu.addItem(settings)
        menu.addItem(.separator())
        menu.addItem(item(L(ko: "CokacRecorder 가리기", en: "Hide CokacRecorder", ja: "CokacRecorderを非表示", zh: "隐藏 CokacRecorder"),
                          #selector(NSApplication.hide(_:)), "h"))
        let others = item(L(ko: "기타 가리기", en: "Hide Others", ja: "ほかを非表示", zh: "隐藏其他"),
                          #selector(NSApplication.hideOtherApplications(_:)), "h")
        others.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(others)
        menu.addItem(item(L(ko: "모두 보기", en: "Show All", ja: "すべてを表示", zh: "全部显示"),
                          #selector(NSApplication.unhideAllApplications(_:)), ""))
        menu.addItem(.separator())
        menu.addItem(item(L(ko: "CokacRecorder 종료", en: "Quit CokacRecorder", ja: "CokacRecorderを終了", zh: "退出 CokacRecorder"),
                          #selector(NSApplication.terminate(_:)), "q"))
        return menu
    }

    private static func editMenu() -> NSMenu {
        let menu = NSMenu(title: L(ko: "편집", en: "Edit", ja: "編集", zh: "编辑"))
        menu.addItem(item(L(ko: "실행 취소", en: "Undo", ja: "取り消す", zh: "撤销"), Selector(("undo:")), "z"))
        let redo = item(L(ko: "실행 복귀", en: "Redo", ja: "やり直す", zh: "重做"), Selector(("redo:")), "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(redo)
        menu.addItem(.separator())
        menu.addItem(item(L(ko: "오려두기", en: "Cut", ja: "カット", zh: "剪切"), #selector(NSText.cut(_:)), "x"))
        menu.addItem(item(L(ko: "복사하기", en: "Copy", ja: "コピー", zh: "拷贝"), #selector(NSText.copy(_:)), "c"))
        menu.addItem(item(L(ko: "붙여넣기", en: "Paste", ja: "ペースト", zh: "粘贴"), #selector(NSText.paste(_:)), "v"))
        menu.addItem(item(L(ko: "전체 선택", en: "Select All", ja: "すべてを選択", zh: "全选"), #selector(NSText.selectAll(_:)), "a"))
        return menu
    }

    private static func windowMenu() -> NSMenu {
        let menu = NSMenu(title: L(ko: "윈도우", en: "Window", ja: "ウインドウ", zh: "窗口"))
        menu.addItem(item(L(ko: "닫기", en: "Close", ja: "閉じる", zh: "关闭"), #selector(NSWindow.performClose(_:)), "w"))
        return menu
    }

    private static func item(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
        NSMenuItem(title: title, action: action, keyEquivalent: key)
    }

    private static func submenu(_ menu: NSMenu, title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }
}
