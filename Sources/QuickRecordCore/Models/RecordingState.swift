import Foundation

/// The recording lifecycle (PRD 6.3): idle → preparing → recording → finalizing → idle.
/// A failure moves to `.failed`, which behaves like `.idle` for new toggles and
/// returns to `.idle` on its own after a short display period.
public enum RecordingPhase: Equatable, Sendable {
    case idle
    case preparing
    case recording(RecordingSessionInfo)
    case finalizing
    case failed(RecordingError)

    /// True while a toggle would start a new recording.
    public var acceptsStart: Bool {
        switch self {
        case .idle, .failed: return true
        default: return false
        }
    }

    public var isBusy: Bool {
        switch self {
        case .preparing, .finalizing: return true
        default: return false
        }
    }

    public var isRecording: Bool {
        if case .recording = self { return true }
        return false
    }
}

public struct RecordingSessionInfo: Equatable, Sendable {
    public let id: UUID
    public let startedAt: Date
    public let displayID: UInt32
    public let pixelWidth: Int
    public let pixelHeight: Int

    public init(id: UUID, startedAt: Date, displayID: UInt32, pixelWidth: Int, pixelHeight: Int) {
        self.id = id
        self.startedAt = startedAt
        self.displayID = displayID
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }
}

/// Why a recording stopped.
public enum StopReason: Equatable, Sendable {
    case user
    case lowDiskSpace
    case displayDisconnected
    case systemSleep
    case screenLocked
    case appTerminating
    case streamStopped(String)

    /// Whether the stop was something the user should be told about.
    public var isInterruption: Bool { self != .user }

    public var userMessage: String {
        switch self {
        case .user: return L(ko: "녹화를 종료했습니다.", en: "Recording stopped.", ja: "録画を終了しました。", zh: "录制已停止。")
        case .lowDiskSpace: return L(ko: "디스크 여유 공간이 부족해 녹화를 종료했습니다.", en: "Recording stopped because the disk is almost full.", ja: "ディスクの空き容量が不足したため録画を終了しました。", zh: "磁盘空间不足，录制已停止。")
        case .displayDisconnected: return L(ko: "녹화 중인 모니터가 분리되어 녹화를 종료했습니다.", en: "Recording stopped because the display was disconnected.", ja: "録画中のディスプレイが外されたため録画を終了しました。", zh: "正在录制的显示器已断开，录制已停止。")
        case .systemSleep: return L(ko: "시스템이 잠자기 상태로 전환되어 녹화를 종료했습니다.", en: "Recording stopped because the Mac went to sleep.", ja: "Macがスリープしたため録画を終了しました。", zh: "Mac 进入睡眠，录制已停止。")
        case .screenLocked: return L(ko: "화면이 잠겨 녹화를 종료했습니다.", en: "Recording stopped because the screen was locked.", ja: "画面がロックされたため録画を終了しました。", zh: "屏幕已锁定，录制已停止。")
        case .appTerminating: return L(ko: "앱 종료로 녹화를 종료했습니다.", en: "Recording stopped because the app quit.", ja: "アプリの終了により録画を終了しました。", zh: "应用退出，录制已停止。")
        case .streamStopped(let detail): return L(ko: "시스템이 화면 캡처를 중단했습니다. (\(detail))", en: "macOS stopped the screen capture. (\(detail))", ja: "macOSが画面キャプチャを停止しました。(\(detail))", zh: "macOS 停止了屏幕捕获。(\(detail))")
        }
    }
}

/// The result of pressing the hotkey or choosing the menu toggle item.
public enum ToggleResult: Equatable, Sendable {
    case starting
    case stopping
    /// Ignored because a start or finalize is in progress.
    case ignoredBusy(RecordingPhase)
}

/// Feedback shown after a recording, independent of the phase (PRD 6.3).
public struct CompletionFeedback: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// Saved and copied to the clipboard.
        case copied
        /// Saved; auto-copy is turned off.
        case savedOnly
        /// Saved, but writing to the clipboard failed. The file is kept.
        case copyFailed
    }

    public let kind: Kind
    public let item: RecordingItem
    public let stopReason: StopReason

    public init(kind: Kind, item: RecordingItem, stopReason: StopReason) {
        self.kind = kind
        self.item = item
        self.stopReason = stopReason
    }
}

/// Events for sound, notifications and alerts in the app layer.
public enum CoordinatorEvent: Equatable, Sendable {
    case recordingStarted(RecordingSessionInfo)
    case recordingCompleted(CompletionFeedback)
    case failed(RecordingError)
    case toggleIgnored(RecordingPhase)
    case recovered([RecordingItem])
    /// Sent after `recordingCompleted` or `failed` when the recording was stopped because
    /// free space fell below the limit set in settings.
    case stoppedForLowDiskSpace(LowDiskSpaceStop)
}

/// A recording stopped because free disk space fell below the limit.
public struct LowDiskSpaceStop: Equatable, Sendable {
    /// Free space when the recording was stopped.
    public let availableBytes: Int64
    /// The limit set in settings (`AppSettings.minimumFreeBytes`).
    public let limitBytes: Int64
    /// A folder on the volume that ran low: the app's own folder or the recordings folder.
    public let volume: URL
    /// The recording, saved up to the stop; nil when saving failed.
    public var savedItem: RecordingItem?
    public var savedURL: URL?
    public var saveError: RecordingError?

    public init(availableBytes: Int64, limitBytes: Int64, volume: URL) {
        self.availableBytes = availableBytes
        self.limitBytes = limitBytes
        self.volume = volume
    }
}
