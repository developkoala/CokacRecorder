import AppKit
import AVFoundation
import CoreGraphics
import OSLog
import QuickRecordCore
import ScreenCaptureKit

// MARK: - Permission

/// Screen Recording permission (PRD FR-02, 7). The global hotkey uses Carbon
/// `RegisterEventHotKey`, which needs neither Accessibility nor Input Monitoring.
@MainActor
final class PermissionService: ScreenCapturePermissionChecking {
    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!

    /// Lets every recording attempt go to ScreenCaptureKit, which is the authority:
    /// it refuses with `userDeclined` (→ `.permissionDenied`) when access is missing.
    /// `CGPreflightScreenCaptureAccess()` alone is not trusted here: it can report
    /// "denied" for an app whose access is granted, e.g. before a relaunch or when
    /// the stored grant belongs to an earlier build's signature.
    func hasScreenCaptureAccess() -> Bool {
        true
    }

    /// The quick, possibly stale answer, for polling the UI.
    var preflight: Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// The real answer: asks ScreenCaptureKit for the shareable content.
    func probe() async -> Bool {
        do {
            _ = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            Logger(subsystem: "com.cokac.CokacRecorder", category: "Permission")
                .notice("Probe: ScreenCaptureKit access OK (preflight \(CGPreflightScreenCaptureAccess(), privacy: .public))")
            return true
        } catch {
            Logger(subsystem: "com.cokac.CokacRecorder", category: "Permission")
                .error("Probe: ScreenCaptureKit refused: \(String(describing: error), privacy: .public) (preflight \(CGPreflightScreenCaptureAccess(), privacy: .public))")
            return false
        }
    }

    /// Shows the system prompt the first time; later calls only return the state.
    @discardableResult
    func requestAccess() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    func openSystemSettings() {
        NSWorkspace.shared.open(Self.settingsURL)
    }
}

// MARK: - Displays

@MainActor
final class DisplaySelectionService: DisplayProviding {
    func displays() -> [DisplayInfo] {
        NSScreen.screens.compactMap { screen in
            guard let id = Self.displayID(of: screen) else { return nil }
            let frame = screen.frame
            return DisplayInfo(
                id: id,
                x: frame.origin.x,
                y: frame.origin.y,
                width: frame.width,
                height: frame.height,
                backingScale: screen.backingScaleFactor
            )
        }
    }

    func cursorLocation() -> (x: Double, y: Double) {
        let point = NSEvent.mouseLocation
        return (point.x, point.y)
    }

    func primaryDisplayID() -> UInt32? {
        CGMainDisplayID()
    }

    static func displayID(of screen: NSScreen) -> UInt32? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}

// MARK: - Validation

/// PRD 5.3: existence and size are checked by the coordinator; this checks for a
/// playable video track with a positive duration.
@MainActor
final class VideoValidator: VideoValidating {
    enum ValidationError: LocalizedError {
        case notPlayable, noVideoTrack, zeroDuration

        var errorDescription: String? {
            switch self {
            case .notPlayable: return L(ko: "재생할 수 없는 파일", en: "the file can't be played", ja: "再生できないファイル", zh: "文件无法播放")
            case .noVideoTrack: return L(ko: "비디오 트랙 없음", en: "no video track", ja: "ビデオトラックなし", zh: "没有视频轨道")
            case .zeroDuration: return L(ko: "길이가 0인 영상", en: "the video has no length", ja: "長さが0の動画", zh: "视频时长为 0")
            }
        }
    }

    func validateVideo(at url: URL) async throws -> VideoInfo {
        let asset = AVURLAsset(url: url)
        let (duration, isPlayable) = try await asset.load(.duration, .isPlayable)
        guard isPlayable else { throw ValidationError.notPlayable }
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard let track = tracks.first else { throw ValidationError.noVideoTrack }
        let seconds = duration.seconds
        guard seconds.isFinite, seconds > 0 else { throw ValidationError.zeroDuration }
        let size = try? await track.load(.naturalSize)
        return VideoInfo(
            durationSeconds: seconds,
            pixelSize: size.map { PixelSize(width: Int($0.width.rounded()), height: Int($0.height.rounded())) }
        )
    }
}

// MARK: - Clipboard

/// PRD 5.3: puts a file URL object on the pasteboard, the same kind of entry
/// Finder writes when a file is copied. The video is never read into memory.
@MainActor
final class ClipboardService: ClipboardWriting {
    private let pasteboard = NSPasteboard.general

    func writeFileURL(_ url: URL) -> Bool {
        guard url.isFileURL, FileManager.default.fileExists(atPath: url.path) else { return false }
        pasteboard.clearContents()
        return pasteboard.writeObjects([url as NSURL])
    }

    func snapshot() -> ClipboardSnapshot? {
        guard let objects = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) else {
            return nil
        }
        let urls = objects.compactMap { $0 as? URL }
        return ClipboardSnapshot(changeCount: pasteboard.changeCount, fileURLs: urls)
    }
}

extension RecordingStore {
    /// Opens the recordings folder in Finder with the newest recording selected
    /// (`newestExistingURL`), or just the folder when it holds no recording, and brings
    /// Finder to the front.
    ///
    /// Since macOS 14 activation is cooperative: Finder comes forward only if the app that
    /// asks is the active one and hands activation over. Called from its shortcut, CokacRecorder is
    /// in the background, so the Finder window opened behind the app in use. So: take
    /// activation first (the key press was the user asking CokacRecorder for something),
    /// yield it to Finder, then open; and if Finder still isn't in front, ask it directly.
    func revealNewestInFinder() {
        let finderID = "com.apple.finder"
        NSApp.activate()
        NSApp.yieldActivation(toApplicationWithBundleIdentifier: finderID)
        if let newest = newestExistingURL {
            NSWorkspace.shared.activateFileViewerSelecting([newest])
        } else {
            NSWorkspace.shared.open(recordingsDirectory)
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier != finderID,
                  let finder = NSRunningApplication.runningApplications(withBundleIdentifier: finderID).first
            else { return }
            Logger(subsystem: "com.cokac.CokacRecorder", category: "Folder")
                .notice("Finder not in front after opening the folder; activating it")
            finder.activate(options: [])
        }
    }
}
