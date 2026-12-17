import AppKit
import QuickRecordCore

/// The menu bar item (PRD 4.2). Its icon follows the coordinator's phase; the
/// recording indicator cannot be hidden. Opening the menu does not activate the app.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    struct Actions {
        var toggle: () -> Void
        var openSettings: () -> Void
        var openPermissionHelp: () -> Void
        var quit: () -> Void
    }

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let coordinator: RecordingCoordinator
    private let settings: SettingsStore
    private let actions: Actions
    private var elapsedTimer: Timer?
    private var flashState: (symbol: String, until: Date)?
    private var flashTimer: Timer?

    /// A hotkey registration problem shown at the top of the menu.
    var hotkeyProblem: String? {
        didSet { refresh() }
    }

    init(coordinator: RecordingCoordinator, settings: SettingsStore, actions: Actions) {
        self.coordinator = coordinator
        self.settings = settings
        self.actions = actions
        super.init()
        statusItem.autosaveName = "CokacRecorderStatusItem"
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        statusItem.button?.imagePosition = .imageLeading
        statusItem.button?.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        coordinator.addObserver { [weak self] in self?.refresh() }
        refresh()
    }

    // MARK: Icon

    func refresh() {
        guard let button = statusItem.button else { return }
        let phase = coordinator.phase
        updateElapsedTimer(for: phase)

        var title = ""
        let image: NSImage?
        let label: String

        if let flashState, flashState.until > Date(), !phase.isRecording {
            image = symbol(flashState.symbol, label: L(ko: "알림", en: "Notice", ja: "お知らせ", zh: "提示"))
            label = "CokacRecorder"
        } else {
            switch phase {
            case .idle:
                if let feedback = coordinator.feedback {
                    switch feedback.kind {
                    case .copied:
                        image = symbol("checkmark.circle.fill", label: L(ko: "클립보드에 복사됨", en: "Copied to clipboard", ja: "クリップボードにコピー済み", zh: "已复制到剪贴板"))
                        label = L(ko: "CokacRecorder: 영상을 클립보드에 복사함", en: "CokacRecorder: video copied to the clipboard", ja: "CokacRecorder: 動画をクリップボードにコピーしました", zh: "CokacRecorder：视频已复制到剪贴板")
                    case .savedOnly:
                        image = symbol("checkmark.circle", label: L(ko: "저장됨", en: "Saved", ja: "保存済み", zh: "已保存"))
                        label = L(ko: "CokacRecorder: 영상을 저장함", en: "CokacRecorder: video saved", ja: "CokacRecorder: 動画を保存しました", zh: "CokacRecorder：视频已保存")
                    case .copyFailed:
                        image = symbol("exclamationmark.circle", label: L(ko: "복사 실패", en: "Copy failed", ja: "コピー失敗", zh: "复制失败"))
                        label = L(ko: "CokacRecorder: 저장했지만 복사하지 못함", en: "CokacRecorder: saved, but not copied", ja: "CokacRecorder: 保存しましたがコピーできませんでした", zh: "CokacRecorder：已保存，但未能复制")
                    }
                } else if hotkeyProblem != nil {
                    image = symbol("video.badge.exclamationmark", label: L(ko: "단축키 문제", en: "Shortcut problem", ja: "ショートカットの問題", zh: "快捷键问题"), fallback: "video")
                    label = L(ko: "CokacRecorder: 단축키를 등록하지 못함", en: "CokacRecorder: the shortcut could not be registered", ja: "CokacRecorder: ショートカットを登録できませんでした", zh: "CokacRecorder：无法注册快捷键")
                } else {
                    image = symbol("video", label: L(ko: "CokacRecorder 대기 중", en: "CokacRecorder ready", ja: "CokacRecorder 待機中", zh: "CokacRecorder 就绪"))
                    label = L(ko: "CokacRecorder 대기 중", en: "CokacRecorder ready", ja: "CokacRecorder 待機中", zh: "CokacRecorder 就绪")
                }
            case .preparing:
                image = symbol("ellipsis.circle", label: L(ko: "녹화 준비 중", en: "Preparing to record", ja: "録画の準備中", zh: "正在准备录制"))
                label = L(ko: "CokacRecorder: 녹화 준비 중", en: "CokacRecorder: preparing to record", ja: "CokacRecorder: 録画の準備中", zh: "CokacRecorder：正在准备录制")
            case .recording(let info):
                image = recordingSymbol()
                label = L(ko: "CokacRecorder: 녹화 중", en: "CokacRecorder: recording", ja: "CokacRecorder: 録画中", zh: "CokacRecorder：正在录制")
                var parts: [String] = []
                if settings.settings.showsElapsedTime {
                    parts.append(Self.elapsedText(since: info.startedAt))
                }
                if settings.settings.showsRecordedSize, let bytes = coordinator.recordedBytes {
                    parts.append(ByteFormat.string(bytes))
                }
                if !parts.isEmpty {
                    title = " " + parts.joined(separator: " · ")
                }
            case .finalizing:
                image = symbol("arrow.down.circle", label: L(ko: "저장 중", en: "Saving", ja: "保存中", zh: "正在保存"))
                label = L(ko: "CokacRecorder: 저장 중", en: "CokacRecorder: saving", ja: "CokacRecorder: 保存中", zh: "CokacRecorder：正在保存")
            case .failed(let error):
                image = symbol("exclamationmark.triangle", label: L(ko: "오류", en: "Error", ja: "エラー", zh: "错误"))
                label = L(ko: "CokacRecorder 오류: \(error.userMessage)", en: "CokacRecorder error: \(error.userMessage)", ja: "CokacRecorder エラー: \(error.userMessage)", zh: "CokacRecorder 错误：\(error.userMessage)")
            }
        }

        // Same width as the idle icon unless the user turned on the elapsed time or size:
        // a wider item can be hidden by macOS when the menu bar is full.
        statusItem.length = title.isEmpty ? NSStatusItem.squareLength : NSStatusItem.variableLength
        button.image = image
        button.title = title
        button.toolTip = label
        button.setAccessibilityLabel(label)
    }

    /// Briefly shows a symbol, for example after copying again from the menu.
    func flash(_ symbolName: String, seconds: TimeInterval = 1.5) {
        flashState = (symbolName, Date().addingTimeInterval(seconds))
        flashTimer?.invalidate()
        flashTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.flashState = nil
                self?.refresh()
            }
        }
        refresh()
    }

    private func symbol(_ name: String, label: String, fallback: String? = nil) -> NSImage? {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: label)
            ?? fallback.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: label) }
        image?.isTemplate = true
        return image
    }

    private func recordingSymbol() -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(paletteColors: [.systemRed])
        let image = NSImage(systemSymbolName: "record.circle.fill", accessibilityDescription: L(ko: "녹화 중", en: "Recording", ja: "録画中", zh: "正在录制"))?
            .withSymbolConfiguration(configuration)
        image?.isTemplate = false
        return image
    }

    private func updateElapsedTimer(for phase: RecordingPhase) {
        if phase.isRecording {
            guard elapsedTimer == nil else { return }
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
            RunLoop.main.add(timer, forMode: .common)  // keeps ticking while a menu is open
            elapsedTimer = timer
        } else {
            elapsedTimer?.invalidate()
            elapsedTimer = nil
        }
    }

    static func elapsedText(since start: Date) -> String {
        let total = max(0, Int(Date().timeIntervalSince(start)))
        let minutes = total / 60, seconds = total % 60
        return "\(minutes):" + (seconds < 10 ? "0\(seconds)" : "\(seconds)")
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        coordinator.store.pruneMissingFiles()
        menu.removeAllItems()
        let phase = coordinator.phase
        let hotkey = settings.settings.hotkey.displayString

        menu.addItem(disabled(statusLine(for: phase)))
        if let hotkeyProblem {
            let item = disabled("⚠︎ " + hotkeyProblem)
            menu.addItem(item)
        }
        if let error = coordinator.lastError {
            let item = disabled("⚠︎ " + Self.truncate(error.userMessage, 70))
            item.toolTip = error.userMessage
            menu.addItem(item)
            if error.needsPermissionGuidance {
                menu.addItem(action(L(ko: "화면 녹화 권한 설정 열기…", en: "Open Screen Recording Settings…", ja: "画面収録の設定を開く…", zh: "打开录屏权限设置…"), #selector(openPermissionHelp)))
            }
        }
        menu.addItem(.separator())

        let toggleTitle: String
        switch phase {
        case .recording: toggleTitle = L(ko: "녹화 종료", en: "Stop Recording", ja: "録画を停止", zh: "停止录制")
        case .preparing: toggleTitle = L(ko: "녹화 준비 중…", en: "Preparing…", ja: "準備中…", zh: "正在准备…")
        case .finalizing: toggleTitle = L(ko: "저장 중…", en: "Saving…", ja: "保存中…", zh: "正在保存…")
        case .idle, .failed: toggleTitle = L(ko: "녹화 시작", en: "Start Recording", ja: "録画を開始", zh: "开始录制")
        }
        let toggle = action("\(toggleTitle)  (\(hotkey))", #selector(toggleRecording))
        toggle.isEnabled = !phase.isBusy
        menu.addItem(toggle)
        menu.addItem(.separator())

        let items = coordinator.store.recent
        let last = items.first
        let recopy = action(withShortcut(L(ko: "마지막 영상 다시 복사", en: "Copy Last Video Again", ja: "最後の動画をもう一度コピー", zh: "再次复制最近的视频"), .copyLast), #selector(copyItem(_:)))
        recopy.representedObject = last?.id
        recopy.isEnabled = last != nil
        menu.addItem(recopy)
        let reveal = action(L(ko: "마지막 영상 Finder에서 보기", en: "Show Last Video in Finder", ja: "最後の動画をFinderで表示", zh: "在访达中显示最近的视频"), #selector(revealItem(_:)))
        reveal.representedObject = last?.id
        reveal.isEnabled = last != nil
        menu.addItem(reveal)

        let recentItem = NSMenuItem(title: L(ko: "최근 녹화", en: "Recent Recordings", ja: "最近の録画", zh: "最近的录制"), action: nil, keyEquivalent: "")
        let recentMenu = NSMenu()
        recentMenu.autoenablesItems = false
        if items.isEmpty {
            recentMenu.addItem(disabled(L(ko: "녹화 없음", en: "No Recordings", ja: "録画なし", zh: "没有录制")))
        } else {
            for item in items {
                recentMenu.addItem(recentMenuItem(for: item))
            }
        }
        recentItem.submenu = recentMenu
        menu.addItem(recentItem)
        menu.addItem(action(withShortcut(L(ko: "녹화 폴더 열기", en: "Open Recordings Folder", ja: "録画フォルダを開く", zh: "打开录制文件夹"), .openFolder), #selector(openFolder)))
        menu.addItem(.separator())

        let settingsItem = action(L(ko: "설정…", en: "Settings…", ja: "設定…", zh: "设置…"), #selector(openSettings))
        settingsItem.keyEquivalent = ","
        menu.addItem(settingsItem)
        let quit = action(L(ko: "CokacRecorder 종료", en: "Quit CokacRecorder", ja: "CokacRecorderを終了", zh: "退出 CokacRecorder"), #selector(quit))
        quit.keyEquivalent = "q"
        menu.addItem(quit)

        menu.addItem(.separator())
        menu.addItem(action(L(ko: "코드깎는노인 유튜브채널", en: "CodingArtisan on YouTube",
                              ja: "CodingArtisan YouTubeチャンネル", zh: "CodingArtisan YouTube 频道"),
                            #selector(openYouTubeChannel)))
    }

    private func statusLine(for phase: RecordingPhase) -> String {
        switch phase {
        case .idle, .failed: return L(ko: "대기 중", en: "Ready", ja: "待機中", zh: "就绪")
        case .preparing: return L(ko: "녹화 준비 중…", en: "Preparing…", ja: "準備中…", zh: "正在准备…")
        case .recording(let info):
            var progress = Self.elapsedText(since: info.startedAt)
            if let bytes = coordinator.recordedBytes { progress += " · " + ByteFormat.string(bytes) }
            return L(ko: "녹화 중 · \(progress)", en: "Recording · \(progress)", ja: "録画中 · \(progress)", zh: "正在录制 · \(progress)")
        case .finalizing: return L(ko: "파일 저장 및 확인 중…", en: "Saving and checking the file…", ja: "ファイルを保存・確認中…", zh: "正在保存并检查文件…")
        }
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        // Month, day and time in the order and words of the UI language.
        f.locale = Locale(identifier: AppLanguage.current.rawValue)
        f.setLocalizedDateFormatFromTemplate("MMMd HH:mm:ss")
        return f
    }()

    private func recentMenuItem(for item: RecordingItem) -> NSMenuItem {
        var title = "\(Self.dateFormatter.string(from: item.createdAt))  ·  \(item.durationText)  ·  \(ByteFormat.string(item.sizeBytes))"
        if item.isPinned { title = "📌 " + title }
        if item.isRecovered { title += L(ko: "  (복구됨)", en: "  (recovered)", ja: "  （復元）", zh: "  （已恢复）") }
        let menuItem = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        for (label, selector) in [
            (L(ko: "클립보드에 복사", en: "Copy to Clipboard", ja: "クリップボードにコピー", zh: "复制到剪贴板"), #selector(copyItem(_:))),
            (L(ko: "Finder에서 보기", en: "Show in Finder", ja: "Finderで表示", zh: "在访达中显示"), #selector(revealItem(_:))),
            (item.isPinned ? L(ko: "고정 해제", en: "Unpin", ja: "固定を解除", zh: "取消固定") : L(ko: "고정 (자동 정리 제외)", en: "Pin (keep from cleanup)", ja: "固定（自動整理から除外）", zh: "固定（不自动清理）"), #selector(togglePin(_:))),
            (L(ko: "삭제", en: "Delete", ja: "削除", zh: "删除"), #selector(deleteItem(_:))),
        ] {
            let entry = action(label, selector)
            entry.representedObject = item.id
            submenu.addItem(entry)
        }
        menuItem.submenu = submenu
        return menuItem
    }

    private func action(_ title: String, _ selector: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
        item.target = self
        return item
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private static func truncate(_ text: String, _ length: Int) -> String {
        text.count <= length ? text : String(text.prefix(length - 1)) + "…"
    }

    private func item(from sender: Any?) -> RecordingItem? {
        guard let id = (sender as? NSMenuItem)?.representedObject as? UUID else { return nil }
        return coordinator.store.item(id: id)
    }

    // MARK: Menu actions

    @objc private func toggleRecording() { actions.toggle() }
    @objc private func openSettings() { actions.openSettings() }
    @objc private func openPermissionHelp() { actions.openPermissionHelp() }
    @objc private func quit() { actions.quit() }

    @objc private func copyItem(_ sender: Any?) {
        guard let item = item(from: sender) else { return }
        copyToClipboard(item)
    }

    /// The global shortcut for `action`, when it is on, after the title as the recording item
    /// shows its own: "Open Recordings Folder  (⌃⌥⌘F)".
    private func withShortcut(_ title: String, _ action: ShortcutAction) -> String {
        let current = settings.settings
        guard current.isEnabled(action) else { return title }
        return "\(title)  (\(current.combo(for: action).displayString))"
    }

    /// The copy-last shortcut (`ShortcutAction.copyLast`): the same as Copy Last Video Again
    /// in the menu. With no recording yet, a beep.
    func copyLastVideo() {
        guard let last = coordinator.store.recent.first else {
            NSSound.beep()
            return
        }
        copyToClipboard(last)
    }

    private func copyToClipboard(_ item: RecordingItem) {
        switch coordinator.copy(item) {
        case .copied:
            flash("checkmark.circle.fill")
        case .fileMissing:
            flash("exclamationmark.circle")
            showMissingFileAlert()
        case .failed:
            flash("exclamationmark.circle")
        }
    }

    @objc private func revealItem(_ sender: Any?) {
        guard let item = item(from: sender) else { return }
        let url = coordinator.store.url(for: item)
        guard FileManager.default.fileExists(atPath: url.path) else {
            coordinator.store.pruneMissingFiles()
            return showMissingFileAlert()
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func togglePin(_ sender: Any?) {
        guard let item = item(from: sender) else { return }
        coordinator.setPinned(!item.isPinned, item: item)
    }

    @objc private func deleteItem(_ sender: Any?) {
        guard let item = item(from: sender) else { return }
        coordinator.delete(item)
    }

    @objc private func openYouTubeChannel() {
        guard let url = URL(string: "https://www.youtube.com/@CodingArtisan") else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func openFolder() {
        coordinator.store.revealNewestInFinder()
    }

    private func showMissingFileAlert() {
        let alert = NSAlert()
        alert.messageText = L(ko: "영상 파일을 찾을 수 없습니다", en: "The video file can't be found", ja: "動画ファイルが見つかりません", zh: "找不到视频文件")
        alert.informativeText = L(ko: "파일이 삭제되었거나 이동되어 다시 복사할 수 없습니다. 최근 녹화 목록을 갱신했습니다. 클립보드는 변경하지 않았습니다.", en: "The file was deleted or moved, so it can't be copied again. The recent list has been updated. The clipboard was not changed.", ja: "ファイルが削除または移動されたため、もう一度コピーできません。最近の録画を更新しました。クリップボードは変更していません。", zh: "文件已被删除或移动，无法再次复制。已更新最近的录制列表。剪贴板未更改。")
        NSApp.activate()
        alert.runModal()
    }
}
