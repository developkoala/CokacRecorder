import Foundation

public enum ResolutionPreset: String, Codable, CaseIterable, Sendable {
    case original
    case hd720
    case fullHD1080
    case uhd2160

    public var title: String {
        switch self {
        case .original: return L(ko: "원본", en: "Original", ja: "オリジナル", zh: "原始尺寸")
        case .hd720: return L(ko: "1280×720 이내", en: "Up to 1280×720", ja: "1280×720以内", zh: "不超过 1280×720")
        case .fullHD1080: return L(ko: "1920×1080 이내", en: "Up to 1920×1080", ja: "1920×1080以内", zh: "不超过 1920×1080")
        case .uhd2160: return L(ko: "3840×2160 이내", en: "Up to 3840×2160", ja: "3840×2160以内", zh: "不超过 3840×2160")
        }
    }

    /// The bounding box as (long edge, short edge); nil for original.
    public var boundingBox: (long: Int, short: Int)? {
        switch self {
        case .original: return nil
        case .hd720: return (1280, 720)
        case .fullHD1080: return (1920, 1080)
        case .uhd2160: return (3840, 2160)
        }
    }
}

/// The video codec of the MP4.
public enum VideoCodec: String, Codable, CaseIterable, Sendable {
    /// Smaller files at the same quality; some older apps, browsers and Windows setups can't play it.
    case hevc
    /// Plays almost everywhere; larger files.
    case h264

    public var shortName: String {
        switch self {
        case .hevc: return "HEVC"
        case .h264: return "H.264"
        }
    }

    public var title: String {
        switch self {
        case .hevc: return L(ko: "HEVC (H.265) · 용량 우선", en: "HEVC (H.265) · smaller files", ja: "HEVC (H.265) · 容量優先", zh: "HEVC (H.265) · 文件更小")
        case .h264: return L(ko: "H.264 · 호환성 우선", en: "H.264 · widest compatibility", ja: "H.264 · 互換性優先", zh: "H.264 · 兼容性最好")
        }
    }

    /// Largest frame the encoder takes, as (long edge, short edge).
    public var sizeLimit: (long: Int, short: Int) {
        switch self {
        case .hevc: return (8192, 4320)
        case .h264: return (4096, 2304)
        }
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public static let supportedFrameRates = [15, 30, 60]
    public static let gigabyte: Int64 = 1_000_000_000

    public var hotkey: KeyCombo = .defaultToggle
    public var resolution: ResolutionPreset = .fullHD1080
    /// HEVC by default for smaller files (the user's decision, 2026-12-15; PRD 5.2 had H.264).
    public var videoCodec: VideoCodec = .hevc
    public var framesPerSecond: Int = 30
    public var showsCursor: Bool = true
    /// Click and drag indicator (a circle around the cursor while a button is down).
    public var showsMouseClicks: Bool = true
    /// Sound the Mac plays (apps, browser). Uses the Screen Recording permission only.
    public var recordsSystemAudio: Bool = true
    /// The microphone. Off by default: it needs the Microphone permission and would pick
    /// up voices and room sound.
    public var recordsMicrophone: Bool = false
    /// Shows every key pressed while recording. On by default (the user's decision,
    /// 2026-12-15), although it needs the Input Monitoring permission and puts what is
    /// typed into the video; PRD 7 had asked not to require that permission by default.
    public var showsKeystrokes: Bool = true
    public var autoCopy: Bool = true
    public var playsSound: Bool = true
    public var showsNotification: Bool = true
    /// Off by default: the elapsed time widens the menu bar item, and on a full menu
    /// bar (notched MacBooks) macOS then hides the item, which looks like a quit.
    public var showsElapsedTime: Bool = false
    /// Automatic cleanup (at launch, before and after each recording). When off nothing
    /// is deleted automatically and the storage limit does not block recording.
    public var autoCleanup: Bool = true
    public var retentionDays: Int = 7
    public var maxStorageBytes: Int64 = 5 * AppSettings.gigabyte
    public var hasCompletedOnboarding: Bool = false

    public init() {}

    enum CodingKeys: String, CodingKey {
        case hotkey, resolution, videoCodec, framesPerSecond, showsCursor, showsMouseClicks, recordsSystemAudio, recordsMicrophone, autoCopy, playsSound, showsNotification
        // A new key, so a stored `true` from builds where it was the default is not carried over.
        case showsElapsedTime = "showsElapsedTimeInMenuBar"
        // A new key, so the `false` stored while the default was off is not carried over.
        case showsKeystrokes = "showsKeystrokesV2"
        case autoCleanup, retentionDays, maxStorageBytes, hasCompletedOnboarding
    }

    /// Missing keys keep their defaults, so older saved settings still load.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        hotkey = try c.decodeIfPresent(KeyCombo.self, forKey: .hotkey) ?? d.hotkey
        resolution = (try? c.decodeIfPresent(ResolutionPreset.self, forKey: .resolution)) ?? d.resolution
        videoCodec = (try? c.decodeIfPresent(VideoCodec.self, forKey: .videoCodec)) ?? d.videoCodec
        framesPerSecond = try c.decodeIfPresent(Int.self, forKey: .framesPerSecond) ?? d.framesPerSecond
        showsCursor = try c.decodeIfPresent(Bool.self, forKey: .showsCursor) ?? d.showsCursor
        showsMouseClicks = try c.decodeIfPresent(Bool.self, forKey: .showsMouseClicks) ?? d.showsMouseClicks
        recordsSystemAudio = try c.decodeIfPresent(Bool.self, forKey: .recordsSystemAudio) ?? d.recordsSystemAudio
        recordsMicrophone = try c.decodeIfPresent(Bool.self, forKey: .recordsMicrophone) ?? d.recordsMicrophone
        showsKeystrokes = try c.decodeIfPresent(Bool.self, forKey: .showsKeystrokes) ?? d.showsKeystrokes
        autoCopy = try c.decodeIfPresent(Bool.self, forKey: .autoCopy) ?? d.autoCopy
        playsSound = try c.decodeIfPresent(Bool.self, forKey: .playsSound) ?? d.playsSound
        showsNotification = try c.decodeIfPresent(Bool.self, forKey: .showsNotification) ?? d.showsNotification
        showsElapsedTime = try c.decodeIfPresent(Bool.self, forKey: .showsElapsedTime) ?? d.showsElapsedTime
        autoCleanup = try c.decodeIfPresent(Bool.self, forKey: .autoCleanup) ?? d.autoCleanup
        retentionDays = try c.decodeIfPresent(Int.self, forKey: .retentionDays) ?? d.retentionDays
        maxStorageBytes = try c.decodeIfPresent(Int64.self, forKey: .maxStorageBytes) ?? d.maxStorageBytes
        hasCompletedOnboarding = try c.decodeIfPresent(Bool.self, forKey: .hasCompletedOnboarding) ?? d.hasCompletedOnboarding
        self = sanitized()
    }

    /// Clamps values that came from an edited or corrupted file.
    public func sanitized() -> AppSettings {
        var s = self
        if !AppSettings.supportedFrameRates.contains(s.framesPerSecond) { s.framesPerSecond = 30 }
        s.retentionDays = min(max(s.retentionDays, 1), 365)
        s.maxStorageBytes = min(max(s.maxStorageBytes, AppSettings.gigabyte), 500 * AppSettings.gigabyte)
        if s.hotkey.validate() != nil { s.hotkey = .defaultToggle }
        return s
    }

    public var retentionPolicy: RetentionPolicy {
        RetentionPolicy(maxAge: TimeInterval(retentionDays) * 86_400, maxTotalBytes: maxStorageBytes)
    }
}

/// Settings saved as one JSON value in UserDefaults.
public final class SettingsStore: @unchecked Sendable {
    public static let key = "CokacRecorder.settings.v1"
    private let defaults: UserDefaults
    private let lock = NSLock()
    private var cached: AppSettings

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: SettingsStore.key),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            cached = decoded
        } else {
            cached = AppSettings()
        }
    }

    public var settings: AppSettings {
        lock.lock(); defer { lock.unlock() }
        return cached
    }

    public func update(_ change: (inout AppSettings) -> Void) {
        lock.lock()
        var copy = cached
        change(&copy)
        copy = copy.sanitized()
        cached = copy
        lock.unlock()
        if let data = try? JSONEncoder().encode(copy) {
            defaults.set(data, forKey: SettingsStore.key)
        }
    }
}
