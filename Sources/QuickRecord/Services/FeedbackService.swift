import AppKit
import QuickRecordCore
import UserNotifications

/// Sounds and notifications (PRD 4.2). Neither changes the active app.
/// Both can be turned off in settings; the menu bar indicator cannot.
@MainActor
final class FeedbackService {
    private let settings: SettingsStore

    init(settings: SettingsStore) {
        self.settings = settings
    }

    /// UNUserNotificationCenter needs a real .app bundle; `swift run` has none.
    private var canNotify: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    func requestNotificationPermission() {
        guard canNotify else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// No sound: a system sound here is easily mistaken for the "unknown shortcut"
    /// alert (it is the alert sound itself when the user picked it in Sound settings).
    /// The red menu bar icon and the system's own recording indicator show the start.
    func recordingStarted() {}

    /// No sound when a recording ends (the user asked for none); the notification remains.
    func recordingCompleted(_ feedback: CompletionFeedback) {
        switch feedback.kind {
        case .copied:
            var body = L(ko: "\(feedback.item.durationText) 길이의 MP4 파일입니다. 붙여넣기(⌘V)로 첨부하세요.", en: "An MP4 file, \(feedback.item.durationText) long. Paste it (⌘V) to attach.", ja: "長さ\(feedback.item.durationText)のMP4ファイルです。ペースト（⌘V）で添付してください。", zh: "时长 \(feedback.item.durationText) 的 MP4 文件。粘贴（⌘V）即可附加。")
            if feedback.stopReason.isInterruption { body = feedback.stopReason.userMessage + " " + body }
            notify(title: L(ko: "영상을 클립보드에 복사했습니다", en: "Video copied to the clipboard", ja: "動画をクリップボードにコピーしました", zh: "视频已复制到剪贴板"), body: body)
        case .savedOnly:
            var body = L(ko: "메뉴의 최근 녹화에서 복사하거나 Finder에서 볼 수 있습니다.", en: "Copy it from Recent Recordings in the menu, or show it in Finder.", ja: "メニューの「最近の録画」からコピーするか、Finderで表示できます。", zh: "可在菜单的“最近的录制”中复制，或在访达中查看。")
            if feedback.stopReason.isInterruption { body = feedback.stopReason.userMessage + " " + body }
            notify(title: L(ko: "영상을 저장했습니다", en: "Video saved", ja: "動画を保存しました", zh: "视频已保存"), body: body)
        case .copyFailed:
            notify(title: L(ko: "영상은 저장했지만 클립보드 복사에 실패했습니다", en: "The video was saved, but copying to the clipboard failed", ja: "動画は保存しましたが、クリップボードへのコピーに失敗しました", zh: "视频已保存，但复制到剪贴板失败"),
                   body: L(ko: "메뉴에서 ‘마지막 영상 다시 복사’를 선택하세요.", en: "Choose ‘Copy Last Video Again’ in the menu.", ja: "メニューから「最後の動画をもう一度コピー」を選んでください。", zh: "请在菜单中选择“再次复制最近的视频”。"))
        }
    }

    func failed(_ error: RecordingError) {
        play("Basso")
        notify(title: L(ko: "녹화하지 못했습니다", en: "Couldn't record", ja: "録画できませんでした", zh: "无法录制"), body: error.userMessage)
    }

    func busy() {
        NSSound.beep()
    }

    func recovered(count: Int) {
        notify(title: L(ko: "중단된 녹화를 복구했습니다", en: "Interrupted recordings recovered", ja: "中断された録画を復元しました", zh: "已恢复中断的录制"),
               body: L(ko: "이전 실행에서 저장되지 못한 녹화 \(count)개를 최근 녹화에 추가했습니다. 클립보드는 변경하지 않았습니다.", en: "Added \(count) recording(s) that the last run could not finish to Recent Recordings. The clipboard was not changed.", ja: "前回の実行で保存できなかった録画\(count)件を「最近の録画」に追加しました。クリップボードは変更していません。", zh: "已将上次运行中未能保存的 \(count) 个录制添加到“最近的录制”。剪贴板未更改。"))
    }

    private func play(_ name: String) {
        guard settings.settings.playsSound else { return }
        NSSound(named: NSSound.Name(name))?.play()
    }

    private func notify(title: String, body: String) {
        guard settings.settings.showsNotification, canNotify else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { _ in }
    }
}
