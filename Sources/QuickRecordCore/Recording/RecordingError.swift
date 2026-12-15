import Foundation

public enum RecordingError: Error, Equatable, Sendable {
    case permissionDenied
    case insufficientDiskSpace(availableBytes: Int64, requiredBytes: Int64)
    case storageLimitExceeded(usedBytes: Int64, limitBytes: Int64)
    case noDisplay
    case displayUnavailable
    case unsupportedFormat(String)
    case startFailed(String)
    case startTimedOut
    case finalizeTimedOut
    case recordingFailed(String)
    case invalidOutput(String)
    case fileOperationFailed(String)

    /// Whether the app should offer a way to open the Screen Recording settings.
    public var needsPermissionGuidance: Bool { self == .permissionDenied }

    public var userMessage: String {
        switch self {
        case .permissionDenied:
            return L(ko: "화면 녹화 권한이 없습니다. 시스템 설정 › 개인정보 보호 및 보안 › 화면 및 시스템 오디오 녹음에서 CokacRecorder를 허용하세요.", en: "No permission to record the screen. Allow CokacRecorder in System Settings › Privacy & Security › Screen & System Audio Recording.", ja: "画面収録の許可がありません。システム設定 › プライバシーとセキュリティ › 画面とシステムオーディオ収録 でCokacRecorderを許可してください。", zh: "没有录制屏幕的权限。请在“系统设置 › 隐私与安全性 › 录屏与系统录音”中允许 CokacRecorder。")
        case let .insufficientDiskSpace(available, required):
            return L(ko: "디스크 여유 공간이 부족합니다. (남은 공간 \(ByteFormat.string(available)), 필요 \(ByteFormat.string(required)))", en: "Not enough disk space. (\(ByteFormat.string(available)) free, \(ByteFormat.string(required)) needed)", ja: "ディスクの空き容量が不足しています。（空き \(ByteFormat.string(available))、必要 \(ByteFormat.string(required))）", zh: "磁盘空间不足。（剩余 \(ByteFormat.string(available))，需要 \(ByteFormat.string(required))）")
        case let .storageLimitExceeded(used, limit):
            return L(ko: "보관된 녹화가 저장 한도(\(ByteFormat.string(limit)))를 넘었고, 고정되었거나 클립보드에 있는 영상만 남아 정리할 수 없습니다. (사용 중 \(ByteFormat.string(used)))", en: "Saved recordings exceed the storage limit (\(ByteFormat.string(limit))) and only pinned or copied ones are left, so nothing can be cleaned up. (\(ByteFormat.string(used)) in use)", ja: "保存した録画が容量上限（\(ByteFormat.string(limit))）を超えていますが、固定済みかクリップボード上の録画しか残っていないため整理できません。（使用中 \(ByteFormat.string(used))）", zh: "已保存的录制超出存储上限（\(ByteFormat.string(limit))），且只剩已固定或在剪贴板中的录制，无法清理。（已用 \(ByteFormat.string(used))）")
        case .noDisplay:
            return L(ko: "녹화할 수 있는 모니터를 찾지 못했습니다.", en: "No display to record was found.", ja: "録画できるディスプレイが見つかりません。", zh: "找不到可录制的显示器。")
        case .displayUnavailable:
            return L(ko: "선택한 모니터를 캡처할 수 없습니다.", en: "The chosen display can't be captured.", ja: "選択したディスプレイをキャプチャできません。", zh: "无法捕获所选显示器。")
        case .unsupportedFormat(let detail):
            return L(ko: "이 Mac에서는 MP4/H.264 녹화를 지원하지 않습니다. (\(detail))", en: "This Mac can't record MP4/H.264. (\(detail))", ja: "このMacではMP4/H.264で録画できません。(\(detail))", zh: "此 Mac 不支持 MP4/H.264 录制。(\(detail))")
        case .startFailed(let detail):
            return L(ko: "녹화를 시작하지 못했습니다. (\(detail))", en: "Couldn't start recording. (\(detail))", ja: "録画を開始できませんでした。(\(detail))", zh: "无法开始录制。(\(detail))")
        case .startTimedOut:
            return L(ko: "녹화 시작이 제한 시간 안에 완료되지 않았습니다.", en: "Starting the recording timed out.", ja: "録画の開始がタイムアウトしました。", zh: "开始录制超时。")
        case .finalizeTimedOut:
            return L(ko: "녹화 파일 마무리가 제한 시간 안에 완료되지 않았습니다. 클립보드는 변경하지 않았습니다.", en: "Finishing the recording file timed out. The clipboard was not changed.", ja: "録画ファイルの書き出しがタイムアウトしました。クリップボードは変更していません。", zh: "完成录制文件超时。剪贴板未更改。")
        case .recordingFailed(let detail):
            return L(ko: "녹화 중 오류가 발생했습니다. (\(detail))", en: "An error occurred while recording. (\(detail))", ja: "録画中にエラーが発生しました。(\(detail))", zh: "录制时出错。(\(detail))")
        case .invalidOutput(let detail):
            return L(ko: "녹화 파일이 올바르지 않아 복사하지 않았습니다. (\(detail))", en: "The recording file is not valid, so it was not copied. (\(detail))", ja: "録画ファイルが正しくないためコピーしませんでした。(\(detail))", zh: "录制文件无效，未复制。(\(detail))")
        case .fileOperationFailed(let detail):
            return L(ko: "파일 저장 중 오류가 발생했습니다. (\(detail))", en: "An error occurred while saving the file. (\(detail))", ja: "ファイルの保存中にエラーが発生しました。(\(detail))", zh: "保存文件时出错。(\(detail))")
        }
    }
}

public enum ByteFormat {
    public static func string(_ bytes: Int64) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var value = Double(bytes)
        var index = 0
        while abs(value) >= 1000, index < units.count - 1 {
            value /= 1000
            index += 1
        }
        if index == 0 { return "\(bytes) B" }
        let number = String(format: value >= 100 ? "%.0f" : "%.1f", value)
        return "\(number) \(units[index])"
    }
}
