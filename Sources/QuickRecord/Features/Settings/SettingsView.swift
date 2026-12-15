import AppKit
import QuickRecordCore
import SwiftUI

/// Settings in four sections: General / Shortcut / Recording / Storage (PRD 4.3).
struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        TabView {
            GeneralSettings(model: model)
                .tabItem { Label(L(ko: "일반", en: "General", ja: "一般", zh: "通用"), systemImage: "gearshape") }
            HotkeySettings(model: model)
                .tabItem { Label(L(ko: "단축키", en: "Shortcut", ja: "ショートカット", zh: "快捷键"), systemImage: "keyboard") }
            RecordingSettings(model: model)
                .tabItem { Label(L(ko: "녹화", en: "Recording", ja: "録画", zh: "录制"), systemImage: "record.circle") }
            StorageSettings(model: model)
                .tabItem { Label(L(ko: "저장소", en: "Storage", ja: "ストレージ", zh: "存储"), systemImage: "internaldrive") }
        }
        .frame(width: 520, height: 400)
        .padding()
    }
}

private struct GeneralSettings: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                Toggle(L(ko: "녹화가 끝나면 클립보드에 자동 복사", en: "Copy to the clipboard when a recording ends", ja: "録画終了時にクリップボードへ自動コピー", zh: "录制结束时自动复制到剪贴板"), isOn: model.binding(\.autoCopy))
                Text(L(ko: "켜 두면 녹화를 마칠 때마다 기존 클립보드 내용이 영상 파일로 바뀝니다. 녹화에 실패하면 클립보드는 바꾸지 않습니다. Universal Clipboard를 사용 중이면 복사한 파일 정보가 같은 Apple 계정의 다른 기기로 전달될 수 있습니다.", en: "When on, every finished recording replaces the clipboard with the video file. A failed recording leaves the clipboard alone. With Universal Clipboard, the copied file may reach your other devices on the same Apple Account.", ja: "オンにすると、録画が終わるたびにクリップボードの内容が動画ファイルに置き換わります。録画に失敗した場合は変更しません。ユニバーサルクリップボードを使用している場合、コピーしたファイルが同じApple Accountの他のデバイスに渡ることがあります。", zh: "开启后，每次录制结束都会用视频文件替换剪贴板内容。录制失败时不会更改剪贴板。如果使用通用剪贴板，复制的文件可能会传到同一 Apple 账户的其他设备。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section(L(ko: "알림", en: "Notifications", ja: "通知", zh: "通知")) {
                Toggle(L(ko: "효과음 재생", en: "Play sounds", ja: "効果音を再生", zh: "播放音效"), isOn: model.binding(\.playsSound))
                Toggle(L(ko: "완료 알림 표시", en: "Show a notification when done", ja: "完了時に通知を表示", zh: "完成时显示通知"), isOn: Binding(
                    get: { model.settings.showsNotification },
                    set: { on in
                        model.update { $0.showsNotification = on }
                        if on { model.feedback.requestNotificationPermission() }
                    }
                ))
                Toggle(L(ko: "메뉴바에 녹화 경과 시간 표시", en: "Show elapsed time in the menu bar", ja: "メニューバーに経過時間を表示", zh: "在菜单栏显示已录制时间"), isOn: model.binding(\.showsElapsedTime))
                Text(L(ko: "켜면 녹화 중 아이콘이 넓어집니다. 메뉴바가 가득 차 있으면 macOS가 넓어진 아이콘을 숨길 수 있습니다. 경과 시간은 메뉴를 열면 항상 볼 수 있습니다.", en: "When on, the icon gets wider while recording. On a full menu bar, macOS may hide the wider icon. The elapsed time is always shown when you open the menu.", ja: "オンにすると録画中のアイコンが横に広がります。メニューバーがいっぱいの場合、macOSが広がったアイコンを隠すことがあります。経過時間はメニューを開けばいつでも確認できます。", zh: "开启后，录制时图标会变宽。菜单栏已满时，macOS 可能会隐藏变宽的图标。打开菜单即可随时查看已录制时间。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(L(ko: "녹화 중에는 메뉴바 아이콘이 항상 빨간색으로 표시되며 숨길 수 없습니다.", en: "While recording, the menu bar icon is always red and can't be hidden.", ja: "録画中、メニューバーのアイコンは常に赤く表示され、非表示にはできません。", zh: "录制时，菜单栏图标始终显示为红色，且无法隐藏。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section(L(ko: "시작", en: "Startup", ja: "起動", zh: "启动")) {
                Toggle(L(ko: "로그인 시 자동 실행", en: "Open at login", ja: "ログイン時に起動", zh: "登录时打开"), isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }
                ))
                Text(L(ko: "Mac을 켜거나 다시 시작해 로그인하면 CokacRecorder가 메뉴바에 자동으로 나타납니다. 시스템 설정 › 일반 › 로그인 항목에서도 켜고 끌 수 있습니다.",
                       en: "CokacRecorder appears in the menu bar by itself when you log in after starting or restarting the Mac. You can also turn this on or off in System Settings › General › Login Items.",
                       ja: "Macを起動または再起動してログインすると、CokacRecorderが自動でメニューバーに表示されます。システム設定 › 一般 › ログイン項目でもオン/オフできます。",
                       zh: "开机或重启 Mac 并登录后，CokacRecorder 会自动出现在菜单栏。也可以在“系统设置 › 通用 › 登录项”中开启或关闭。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if model.launchAtLoginNeedsApproval {
                    HStack {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(.orange)
                            .accessibilityHidden(true)
                        Text(L(ko: "시스템 설정에서 허용해야 합니다", en: "Needs your approval in System Settings", ja: "システム設定での許可が必要です", zh: "需要在系统设置中允许"))
                        Spacer()
                        Button(L(ko: "로그인 항목 열기", en: "Open Login Items", ja: "ログイン項目を開く", zh: "打开登录项")) {
                            model.openLoginItemsSettings()
                        }
                    }
                }
                if let error = model.launchAtLoginError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Section(L(ko: "권한", en: "Permissions", ja: "許可", zh: "权限")) {
                HStack {
                    Image(systemName: model.hasPermission ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(model.hasPermission ? .green : .red)
                        .accessibilityHidden(true)
                    Text(model.hasPermission ? L(ko: "화면 녹화 권한 허용됨", en: "Screen Recording allowed", ja: "画面収録を許可済み", zh: "已允许录屏") : L(ko: "화면 녹화 권한 없음", en: "No Screen Recording permission", ja: "画面収録の許可なし", zh: "没有录屏权限"))
                    Spacer()
                    Button(L(ko: "시스템 설정 열기", en: "Open System Settings", ja: "システム設定を開く", zh: "打开系统设置")) { model.permission.openSystemSettings() }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            model.probePermission()
            model.refreshLaunchAtLogin()
        }
    }
}

private struct HotkeySettings: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                LabeledContent(L(ko: "녹화 시작/종료", en: "Start/stop recording", ja: "録画の開始/停止", zh: "开始/停止录制")) {
                    HStack {
                        Text(model.isCapturingHotkey ? L(ko: "새 단축키를 누르세요…", en: "Press the new shortcut…", ja: "新しいショートカットを押してください…", zh: "请按下新快捷键…") : model.settings.hotkey.displayString)
                            .font(.system(.body, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.15)))
                            .accessibilityLabel(L(ko: "현재 단축키 \(model.settings.hotkey.displayString)", en: "Current shortcut \(model.settings.hotkey.displayString)", ja: "現在のショートカット \(model.settings.hotkey.displayString)", zh: "当前快捷键 \(model.settings.hotkey.displayString)"))
                        if model.isCapturingHotkey {
                            Button(L(ko: "취소", en: "Cancel", ja: "キャンセル", zh: "取消")) { model.cancelHotkeyCapture() }
                        } else {
                            Button(L(ko: "변경…", en: "Change…", ja: "変更…", zh: "更改…")) { model.beginHotkeyCapture() }
                        }
                    }
                }
                if let error = model.hotkeyError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button(L(ko: "기본값(⌃⌥⌘R)으로 되돌리기", en: "Reset to default (⌃⌥⌘R)", ja: "デフォルト（⌃⌥⌘R）に戻す", zh: "恢复默认（⌃⌥⌘R）")) { model.setHotkey(.defaultToggle) }
                    .disabled(model.settings.hotkey == .defaultToggle || model.isCapturingHotkey)
            }
            Section {
                Text(L(ko: "같은 단축키로 녹화를 시작하고 종료합니다. 다른 앱을 사용하는 중에도 동작하며, 손쉬운 사용이나 입력 모니터링 권한은 필요하지 않습니다. ⌘ 또는 ⌃를 포함해야 합니다(F1–F20은 단독 사용 가능). 변경 중 Esc를 누르면 취소됩니다.", en: "The same shortcut starts and stops recording, even while you use other apps, without Accessibility or Input Monitoring permission. It must include ⌘ or ⌃ (F1–F20 work alone). Press Esc while changing to cancel.", ja: "同じショートカットで録画を開始・停止します。他のアプリを使用中でも動作し、アクセシビリティや入力監視の許可は不要です。⌘または⌃を含める必要があります（F1〜F20は単独可）。変更中にEscを押すとキャンセルされます。", zh: "同一快捷键用于开始和停止录制。使用其他应用时也有效，且无需辅助功能或输入监控权限。必须包含 ⌘ 或 ⌃（F1–F20 可单独使用）。更改时按 Esc 取消。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .onDisappear { if model.isCapturingHotkey { model.cancelHotkeyCapture() } }
    }
}

private struct RecordingSettings: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                Picker(L(ko: "해상도", en: "Resolution", ja: "解像度", zh: "分辨率"), selection: model.binding(\.resolution)) {
                    ForEach(ResolutionPreset.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Text(L(ko: "화면 비율을 유지한 채 선택한 크기 안에 맞춥니다. 세로 모니터는 상자를 세로로 돌려 적용하며, 원본보다 크게 늘리지 않습니다. H.264를 쓸 때는 ‘원본’도 4096×2304를 넘지 않습니다.", en: "Fits the chosen size while keeping the screen's aspect ratio. Portrait displays use the size turned upright, and nothing is scaled up beyond the original. With H.264, ‘Original’ also stays within 4096×2304.", ja: "画面の縦横比を保ったまま、選択したサイズに収めます。縦向きのディスプレイではサイズを縦にして適用し、元より大きくは拡大しません。H.264では「オリジナル」も4096×2304を超えません。", zh: "保持屏幕宽高比，缩放到所选尺寸以内。竖屏显示器会按竖向尺寸处理，且不会放大到超过原始尺寸。使用 H.264 时，“原始尺寸”也不超过 4096×2304。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Picker(L(ko: "코덱", en: "Codec", ja: "コーデック", zh: "编码"), selection: model.binding(\.videoCodec)) {
                    ForEach(VideoCodec.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Text(L(ko: "HEVC는 같은 화질에서 파일이 더 작습니다. 받는 쪽의 앱·브라우저·Windows가 HEVC를 재생하지 못하면 H.264를 고르세요.",
                       en: "HEVC makes smaller files at the same quality. Choose H.264 if the app, browser or Windows PC on the other end can't play HEVC.",
                       ja: "HEVCは同じ画質でファイルが小さくなります。受け取る側のアプリ・ブラウザ・WindowsでHEVCを再生できない場合はH.264を選んでください。",
                       zh: "HEVC 在相同画质下文件更小。如果对方的应用、浏览器或 Windows 无法播放 HEVC，请选择 H.264。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Picker(L(ko: "프레임 레이트", en: "Frame rate", ja: "フレームレート", zh: "帧率"), selection: model.binding(\.framesPerSecond)) {
                    ForEach(AppSettings.supportedFrameRates, id: \.self) { Text("\($0) fps").tag($0) }
                }
                Toggle(L(ko: "마우스 커서 표시", en: "Show the mouse pointer", ja: "マウスポインタを表示", zh: "显示鼠标指针"), isOn: model.binding(\.showsCursor))
                Toggle(L(ko: "클릭·드래그 표시", en: "Show clicks and drags", ja: "クリックとドラッグを表示", zh: "显示点击和拖动"), isOn: model.binding(\.showsMouseClicks))
                    .disabled(!model.settings.showsCursor)
                Text(L(ko: "녹화 중 마우스 버튼을 누른 위치에 원과 퍼지는 링이 그려지고, 드래그하는 동안에는 원이 커서를 따라가며 지나온 경로가 선으로 남습니다. 옆에 Click · Drag · Drop이 글자로 표시됩니다. 왼쪽 버튼은 노란색, 오른쪽 버튼은 파란색입니다. 커서 표시가 켜져 있을 때만 적용됩니다.", en: "While recording, a circle and an expanding ring mark where a mouse button goes down; during a drag the circle follows the pointer and the path is drawn as a line, with Click · Drag · Drop written next to it. Left button is yellow, right button blue. Applies only when the pointer is shown.", ja: "録画中、マウスボタンを押した位置に円と広がるリングが描かれ、ドラッグ中は円がポインタに付いて動き、通った経路が線で残ります。横に Click · Drag · Drop と表示されます。左ボタンは黄色、右ボタンは青です。ポインタ表示がオンのときのみ有効です。", zh: "录制时，按下鼠标按键的位置会出现一个圆圈和扩散的圆环；拖动时圆圈跟随指针，经过的路径以线条显示，旁边标注 Click · Drag · Drop。左键为黄色，右键为蓝色。仅在显示鼠标指针时生效。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section(L(ko: "소리", en: "Sound", ja: "サウンド", zh: "声音")) {
                Toggle(L(ko: "시스템 소리 녹음", en: "Record system sound", ja: "システムの音を録音", zh: "录制系统声音"), isOn: model.binding(\.recordsSystemAudio))
                Toggle(L(ko: "마이크 녹음", en: "Record the microphone", ja: "マイクを録音", zh: "录制麦克风"), isOn: Binding(
                    get: { model.settings.recordsMicrophone },
                    set: { model.setRecordsMicrophone($0) }
                ))
                Text(L(ko: "시스템 소리는 Mac에서 재생되는 앱·브라우저 소리입니다. 마이크를 켜면 목소리와 주변 소리도 함께 녹음됩니다. CokacRecorder 자신의 효과음은 녹음하지 않습니다.",
                       en: "System sound is what apps and the browser play on the Mac. With the microphone on, your voice and the room are recorded too. CokacRecorder's own sounds are never recorded.",
                       ja: "システムの音はMacで再生されるアプリやブラウザの音です。マイクをオンにすると声や周囲の音も録音されます。CokacRecorder自身の効果音は録音しません。",
                       zh: "系统声音是 Mac 上应用和浏览器播放的声音。开启麦克风后，你的声音和周围的声音也会被录制。CokacRecorder 自身的音效不会被录制。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if model.settings.recordsMicrophone && model.microphoneStatus != .authorized {
                    HStack {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(.orange)
                            .accessibilityHidden(true)
                        Text(L(ko: "마이크 권한이 필요합니다", en: "Microphone permission is needed", ja: "マイクの許可が必要です", zh: "需要麦克风权限"))
                        Spacer()
                        Button(L(ko: "시스템 설정 열기", en: "Open System Settings", ja: "システム設定を開く", zh: "打开系统设置")) {
                            NSWorkspace.shared.open(SettingsModel.microphoneSettingsURL)
                        }
                    }
                }
            }
            Section(L(ko: "키 입력", en: "Keystrokes", ja: "キー入力", zh: "按键")) {
                Toggle(L(ko: "키 입력 표시", en: "Show keystrokes", ja: "キー入力を表示", zh: "显示按键"), isOn: Binding(
                    get: { model.settings.showsKeystrokes },
                    set: { model.setShowsKeystrokes($0) }
                ))
                Text(L(ko: "녹화 중 누른 키를 화면 아래 가운데에 표시합니다. 입력한 글자는 이어서 보이고, ⌘C 같은 단축키와 ↩ ⌫ ⎋ 같은 특수 키는 따로 표시됩니다. 입력한 내용이 영상에 그대로 남으니 공유할 때 주의하세요. 비밀번호 입력란에 친 키는 macOS가 넘겨주지 않아 표시되지 않습니다.", en: "Shows the keys you press while recording at the bottom centre of the screen. Typed text runs together; shortcuts like ⌘C and keys like ↩ ⌫ ⎋ get their own caps. What you type stays in the video, so take care when sharing it. Keys typed into password fields are not passed on by macOS and never show.", ja: "録画中に押したキーを画面下部中央に表示します。入力した文字は続けて表示され、⌘Cのようなショートカットや ↩ ⌫ ⎋ のような特殊キーは個別に表示されます。入力内容はそのまま動画に残るため、共有する際はご注意ください。パスワード欄に入力したキーはmacOSが渡さないため表示されません。", zh: "录制时会在屏幕底部中央显示按下的键。输入的文字连续显示，⌘C 等快捷键和 ↩ ⌫ ⎋ 等特殊键单独显示。输入内容会保留在视频中，分享时请注意。在密码输入框中输入的按键不会由 macOS 传出，因此不会显示。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if model.settings.showsKeystrokes {
                    HStack {
                        Image(systemName: model.hasInputMonitoring ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .foregroundStyle(model.hasInputMonitoring ? .green : .orange)
                            .accessibilityHidden(true)
                        Text(model.hasInputMonitoring ? L(ko: "입력 모니터링 권한 허용됨", en: "Input Monitoring allowed", ja: "入力監視を許可済み", zh: "已允许输入监控") : L(ko: "입력 모니터링 권한이 필요합니다", en: "Input Monitoring permission is needed", ja: "入力監視の許可が必要です", zh: "需要输入监控权限"))
                        Spacer()
                        Button(L(ko: "시스템 설정 열기", en: "Open System Settings", ja: "システム設定を開く", zh: "打开系统设置")) { NSWorkspace.shared.open(SettingsModel.inputMonitoringSettingsURL) }
                    }
                }
            }
            Section {
                LabeledContent(L(ko: "녹화 대상", en: "Records", ja: "録画対象", zh: "录制对象"), value: L(ko: "마우스 커서가 있는 모니터", en: "The display under the mouse pointer", ja: "マウスポインタのあるディスプレイ", zh: "鼠标指针所在的显示器"))
                LabeledContent(L(ko: "형식", en: "Format", ja: "形式", zh: "格式"), value: "MP4 (\(model.settings.videoCodec.shortName), AAC)")
            }
        }
        .formStyle(.grouped)
        .onAppear {
            model.refreshInputMonitoring()
            model.refreshMicrophone()
        }
    }
}

private struct StorageSettings: View {
    @ObservedObject var model: SettingsModel
    @State private var confirmDelete = false

    var body: some View {
        Form {
            Section {
                LabeledContent(L(ko: "저장 위치", en: "Location", ja: "保存場所", zh: "存储位置")) {
                    Button(L(ko: "Finder에서 열기", en: "Open in Finder", ja: "Finderで開く", zh: "在访达中打开")) {
                        NSWorkspace.shared.open(model.coordinator.store.recordingsDirectory)
                    }
                }
                Text(model.coordinator.store.recordingsDirectory.path)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                LabeledContent(L(ko: "사용 중", en: "In use", ja: "使用中", zh: "已用"), value: L(ko: "\(ByteFormat.string(model.usedBytes)) · \(model.recordingCount)개", en: "\(ByteFormat.string(model.usedBytes)) · \(model.recordingCount) recordings", ja: "\(ByteFormat.string(model.usedBytes)) · \(model.recordingCount)件", zh: "\(ByteFormat.string(model.usedBytes)) · \(model.recordingCount) 个"))
            }
            Section(L(ko: "자동 정리", en: "Automatic cleanup", ja: "自動整理", zh: "自动清理")) {
                Toggle(L(ko: "자동 정리 사용", en: "Clean up automatically", ja: "自動整理を使う", zh: "自动清理"), isOn: model.binding(\.autoCleanup))
                if !model.settings.autoCleanup {
                    Text(L(ko: "꺼 두면 영상을 자동으로 삭제하지 않고, 최대 용량을 넘어도 녹화를 막지 않습니다. 필요할 때 ‘지금 정리’로 직접 정리할 수 있습니다.",
                           en: "When off, no recording is deleted automatically and the maximum size never blocks recording. Use ‘Clean Up Now’ whenever you want to tidy up.",
                           ja: "オフにすると録画を自動で削除せず、最大容量を超えても録画を止めません。必要なときに「今すぐ整理」で手動整理できます。",
                           zh: "关闭后不会自动删除录制，超过最大容量也不会阻止录制。需要时可用“立即清理”手动清理。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Picker(L(ko: "보관 기간", en: "Keep for", ja: "保存期間", zh: "保留时间"), selection: model.binding(\.retentionDays)) {
                    ForEach([1, 3, 7, 14, 30, 90], id: \.self) { Text(L(ko: "\($0)일", en: "\($0) days", ja: "\($0)日", zh: "\($0) 天")).tag($0) }
                }
                .disabled(!model.settings.autoCleanup)
                Picker(L(ko: "최대 용량", en: "Maximum size", ja: "最大容量", zh: "最大容量"), selection: model.binding(\.maxStorageBytes)) {
                    ForEach([1, 2, 5, 10, 20, 50] as [Int64], id: \.self) { gb in
                        Text("\(gb) GB").tag(gb * AppSettings.gigabyte)
                    }
                }
                .disabled(!model.settings.autoCleanup)
                Text(L(ko: "기간이 지나거나 용량을 넘으면 오래된 영상부터 삭제합니다. 고정한 영상, 지금 클립보드에 있는 영상, 1시간 안에 복사한 영상은 삭제하지 않습니다.", en: "Recordings past the period or over the size limit are deleted, oldest first. Pinned recordings, the one on the clipboard and any copied within the last hour are kept.", ja: "期間を過ぎたり容量を超えたりすると、古い録画から削除します。固定した録画、現在クリップボードにある録画、1時間以内にコピーした録画は削除しません。", zh: "超过保留时间或容量上限时，从最旧的录制开始删除。已固定的录制、当前在剪贴板中的录制以及一小时内复制过的录制不会被删除。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(L(ko: "지금 정리", en: "Clean Up Now", ja: "今すぐ整理", zh: "立即清理")) { model.applyRetentionNow() }
                    Spacer()
                    Button(L(ko: "고정하지 않은 영상 모두 삭제…", en: "Delete All Unpinned Recordings…", ja: "固定していない録画をすべて削除…", zh: "删除所有未固定的录制…"), role: .destructive) { confirmDelete = true }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { model.refreshStorage() }
        .confirmationDialog(L(ko: "고정하지 않은 영상을 모두 삭제할까요?", en: "Delete all unpinned recordings?", ja: "固定していない録画をすべて削除しますか？", zh: "要删除所有未固定的录制吗？"), isPresented: $confirmDelete) {
            Button(L(ko: "삭제", en: "Delete", ja: "削除", zh: "删除"), role: .destructive) { model.deleteUnpinned() }
        } message: {
            Text(L(ko: "지금 클립보드에 있는 영상은 남겨 둡니다. 삭제한 파일은 되돌릴 수 없습니다.", en: "The recording on the clipboard is kept. Deleted files can't be recovered.", ja: "現在クリップボードにある録画は残します。削除したファイルは元に戻せません。", zh: "当前在剪贴板中的录制会保留。删除的文件无法恢复。"))
        }
    }
}
