import Combine
import QuickRecordCore
import SwiftUI

/// First launch: welcome, Screen Recording permission, hotkey (PRD 4.1).
/// After permission is granted the user starts a recording themselves.
struct OnboardingView: View {
    @ObservedObject var model: SettingsModel
    var relaunch: () -> Void
    var finish: () -> Void

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "video.circle.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("CokacRecorder").font(.title.bold())
                    Text(L(ko: "동영상 녹화를 스크린샷 복사만큼 간단하게", en: "Screen recording as simple as copying a screenshot", ja: "画面録画をスクリーンショットのコピーと同じくらい簡単に", zh: "让录屏像复制截图一样简单")).foregroundStyle(.secondary)
                }
            }

            step(number: 1, title: L(ko: "화면 녹화 권한", en: "Screen Recording permission", ja: "画面収録の許可", zh: "录屏权限")) {
                HStack {
                    Image(systemName: model.hasPermission ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(model.hasPermission ? .green : .orange)
                        .accessibilityHidden(true)
                    Text(model.hasPermission ? L(ko: "허용됨", en: "Allowed", ja: "許可済み", zh: "已允许") : L(ko: "아직 허용되지 않음", en: "Not allowed yet", ja: "まだ許可されていません", zh: "尚未允许"))
                }
                if !model.hasPermission {
                    Text(L(ko: "화면을 녹화하려면 시스템 설정 › 개인정보 보호 및 보안 › 화면 및 시스템 오디오 녹음에서 CokacRecorder를 허용해야 합니다. 허용한 뒤에는 앱을 다시 시작해야 반영될 수 있습니다.", en: "To record the screen, allow CokacRecorder in System Settings › Privacy & Security › Screen & System Audio Recording. After allowing it, the app may need to restart.", ja: "画面を録画するには、システム設定 › プライバシーとセキュリティ › 画面とシステムオーディオ収録 でCokacRecorderを許可してください。許可した後、アプリの再起動が必要な場合があります。", zh: "要录制屏幕，请在“系统设置 › 隐私与安全性 › 录屏与系统录音”中允许 CokacRecorder。允许后可能需要重新启动应用。"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button(L(ko: "권한 요청", en: "Request Permission", ja: "許可をリクエスト", zh: "请求权限")) {
                            model.permission.requestAccess()
                            model.probePermission()
                        }
                        Button(L(ko: "시스템 설정 열기", en: "Open System Settings", ja: "システム設定を開く", zh: "打开系统设置")) { model.permission.openSystemSettings() }
                        Button(L(ko: "다시 시작", en: "Restart", ja: "再起動", zh: "重新启动"), action: relaunch)
                    }
                }
            }

            step(number: 2, title: L(ko: "단축키", en: "Shortcut", ja: "ショートカット", zh: "快捷键")) {
                Text(LocalizedStringKey(L(ko: "어느 앱에서든 **\(model.settings.hotkey.displayString)** 를 누르면 마우스가 있는 화면의 녹화가 시작되고, 다시 누르면 종료됩니다. 단축키는 설정에서 바꿀 수 있습니다.", en: "In any app, press **\(model.settings.hotkey.displayString)** to start recording the screen under the mouse, and press it again to stop. You can change the shortcut in Settings.", ja: "どのアプリでも **\(model.settings.hotkey.displayString)** を押すと、マウスのある画面の録画が始まり、もう一度押すと終了します。ショートカットは設定で変更できます。", zh: "在任何应用中按 **\(model.settings.hotkey.displayString)** 即可开始录制鼠标所在的屏幕，再按一次停止。可在设置中更改快捷键。")))  // LocalizedStringKey: keeps the **bold**
                    .fixedSize(horizontal: false, vertical: true)
                if let error = model.hotkeyErrors[.toggleRecording] {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            }

            step(number: 3, title: L(ko: "붙여넣기", en: "Paste", ja: "ペースト", zh: "粘贴")) {
                Text(L(ko: "녹화가 끝나면 MP4 파일이 클립보드에 복사됩니다. 파일 붙여넣기를 지원하는 앱에서 ⌘V로 첨부하세요. 지원하지 않는 앱에서는 메뉴바의 ‘Finder에서 보기’로 파일을 끌어다 놓을 수 있습니다. 자동 복사를 쓰면 녹화를 마칠 때 기존 클립보드 내용이 바뀝니다.", en: "When a recording ends, the MP4 file is copied to the clipboard. Attach it with ⌘V in apps that accept pasted files. In other apps, use ‘Show in Finder’ in the menu bar menu and drag the file. With auto-copy on, finishing a recording replaces what was on the clipboard.", ja: "録画が終わるとMP4ファイルがクリップボードにコピーされます。ファイルのペーストに対応したアプリでは⌘Vで添付できます。対応していないアプリでは、メニューバーの「Finderで表示」からファイルをドラッグしてください。自動コピーを使うと、録画終了時にクリップボードの内容が置き換わります。", zh: "录制结束后，MP4 文件会复制到剪贴板。在支持粘贴文件的应用中按 ⌘V 即可附加。在不支持的应用中，可通过菜单栏的“在访达中显示”拖动文件。开启自动复制后，结束录制时会替换剪贴板中原有的内容。"))
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button(L(ko: "시작하기", en: "Get Started", ja: "はじめる", zh: "开始使用"), action: finish)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 520)
        .onAppear { model.probePermission() }
        .onReceive(timer) { _ in model.refreshPermission() }
    }

    @ViewBuilder
    private func step<Content: View>(number: Int, title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.headline)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.accentColor.opacity(0.2)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                content()
            }
        }
        .accessibilityElement(children: .contain)
    }
}
