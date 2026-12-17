import Foundation

// Seams between the coordinator and the platform. The macOS app implements them
// with ScreenCaptureKit, AVFoundation and AppKit; tests use fakes.

@MainActor
public protocol ScreenCapturePermissionChecking: AnyObject {
    /// Must not show a system prompt.
    func hasScreenCaptureAccess() -> Bool
}

@MainActor
public protocol DisplayProviding: AnyObject {
    func displays() -> [DisplayInfo]
    /// In the same coordinates as `DisplayInfo`.
    func cursorLocation() -> (x: Double, y: Double)
    func primaryDisplayID() -> UInt32?
}

public struct RecordingRequest: Equatable, Sendable {
    public var displayID: UInt32
    public var outputURL: URL
    public var outputSize: PixelSize
    public var framesPerSecond: Int
    public var showsCursor: Bool
    /// Draw clicks and drags (only with the cursor shown).
    public var showsMouseClicks: Bool
    /// Record the sound the Mac plays.
    public var capturesSystemAudio: Bool
    /// Record the microphone.
    public var capturesMicrophone: Bool
    /// The video codec. outputSize already fits this codec's frame limit.
    public var codec: VideoCodec

    public init(
        displayID: UInt32,
        outputURL: URL,
        outputSize: PixelSize,
        framesPerSecond: Int,
        showsCursor: Bool,
        showsMouseClicks: Bool = false,
        capturesSystemAudio: Bool = false,
        capturesMicrophone: Bool = false,
        codec: VideoCodec = .h264
    ) {
        self.displayID = displayID
        self.outputURL = outputURL
        self.outputSize = outputSize
        self.framesPerSecond = framesPerSecond
        self.showsCursor = showsCursor
        self.showsMouseClicks = showsCursor && showsMouseClicks
        self.capturesSystemAudio = capturesSystemAudio
        self.capturesMicrophone = capturesMicrophone
        self.codec = codec
    }
}

@MainActor
public protocol ScreenRecording: AnyObject {
    /// Returns once the recording output reports that recording has started.
    /// `onInterruption` is called if capture stops without `stop()` being called
    /// (display removed, sleep, permission revoked, stream error).
    func startRecording(
        _ request: RecordingRequest,
        onInterruption: @escaping @MainActor (StopReason) -> Void
    ) async throws -> any ActiveRecording
}

@MainActor
public protocol ActiveRecording: AnyObject, Sendable {
    /// Stops capture and returns only after the recording output reports that
    /// the file is finished (PRD 6.4 step 8). Throws if it reports a failure.
    func stop() async throws
    /// Releases the stream without waiting, after a timeout.
    func cancel()
    /// Bytes written to the file so far, as the recording output reports them; nil when
    /// it can't say (the coordinator then reads the file's size).
    var recordedBytes: Int64? { get }
    /// One of the app's own windows appeared: leave it out of the recording too.
    func refreshExcludedWindows()
}

public extension ActiveRecording {
    var recordedBytes: Int64? { nil }
    func refreshExcludedWindows() {}
}

public struct VideoInfo: Equatable, Sendable {
    public var durationSeconds: Double
    public var pixelSize: PixelSize?

    public init(durationSeconds: Double, pixelSize: PixelSize?) {
        self.durationSeconds = durationSeconds
        self.pixelSize = pixelSize
    }
}

@MainActor
public protocol VideoValidating: AnyObject {
    /// Throws unless the file has a playable video track with a positive duration.
    func validateVideo(at url: URL) async throws -> VideoInfo
}

@MainActor
public protocol ClipboardWriting: AnyObject {
    /// Writes the file URL as a file object (not a path string). Returns false on failure.
    func writeFileURL(_ url: URL) -> Bool
    /// nil when the clipboard cannot be read.
    func snapshot() -> ClipboardSnapshot?
}

public protocol DiskSpaceChecking: AnyObject {
    func availableBytes(for url: URL) -> Int64?
}

/// Free space from the file system attributes; works on any platform.
public final class FileSystemDiskSpace: DiskSpaceChecking {
    public init() {}

    public func availableBytes(for url: URL) -> Int64? {
        #if os(macOS)
        if let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let capacity = values.volumeAvailableCapacityForImportantUsage {
            return capacity
        }
        #endif
        let attributes = try? FileManager.default.attributesOfFileSystem(forPath: url.path)
        return (attributes?[.systemFreeSize] as? NSNumber)?.int64Value
    }
}
