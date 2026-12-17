import Foundation
import XCTest
@testable import QuickRecordCore

@MainActor
final class FakePermission: ScreenCapturePermissionChecking {
    var granted = true
    func hasScreenCaptureAccess() -> Bool { granted }
}

@MainActor
final class FakeDisplays: DisplayProviding {
    var list: [DisplayInfo] = [DisplayInfo(id: 1, x: 0, y: 0, width: 1512, height: 982, backingScale: 2)]
    var cursor: (x: Double, y: Double) = (100, 100)
    var primary: UInt32? = 1
    func displays() -> [DisplayInfo] { list }
    func cursorLocation() -> (x: Double, y: Double) { cursor }
    func primaryDisplayID() -> UInt32? { primary }
}

struct FakeError: Error, Equatable { let message: String }

@MainActor
final class FakeRecording: ActiveRecording {
    enum StopBehavior { case finish(bytes: Int), finishEmpty, fail, hang }

    let request: RecordingRequest
    var stopBehavior: StopBehavior
    var onInterruption: (@MainActor (StopReason) -> Void)?
    private(set) var stopCalls = 0
    private(set) var cancelCalls = 0
    weak var owner: FakeRecorder?
    /// What the recording output reports as written so far; nil to make the coordinator
    /// read the file instead.
    var bytesSoFar: Int64?
    var recordedBytes: Int64? { bytesSoFar }

    init(request: RecordingRequest, stopBehavior: StopBehavior) {
        self.request = request
        self.stopBehavior = stopBehavior
    }

    func stop() async throws {
        stopCalls += 1
        defer { owner?.activeCount -= 1 }
        switch stopBehavior {
        case .finish(let bytes):
            try Data(repeating: 7, count: bytes).write(to: request.outputURL)
        case .finishEmpty:
            try Data().write(to: request.outputURL)
        case .fail:
            throw FakeError(message: "output failed")
        case .hang:
            try? await Task.sleep(nanoseconds: 5_000_000_000)
        }
    }

    func cancel() { cancelCalls += 1 }

    /// Simulates the stream stopping by itself.
    func interrupt(_ reason: StopReason) { onInterruption?(reason) }
}

@MainActor
final class FakeRecorder: ScreenRecording {
    enum StartBehavior { case succeed, fail(Error), delay(seconds: Double) }

    var startBehavior: StartBehavior = .succeed
    var stopBehavior: FakeRecording.StopBehavior = .finish(bytes: 1024)
    private(set) var requests: [RecordingRequest] = []
    private(set) var recordings: [FakeRecording] = []
    var activeCount = 0
    private(set) var maxActiveCount = 0

    func startRecording(
        _ request: RecordingRequest,
        onInterruption: @escaping @MainActor (StopReason) -> Void
    ) async throws -> any ActiveRecording {
        requests.append(request)
        switch startBehavior {
        case .succeed: break
        case .fail(let error): throw error
        case .delay(let seconds): try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        }
        let recording = FakeRecording(request: request, stopBehavior: stopBehavior)
        recording.onInterruption = onInterruption
        recording.owner = self
        recordings.append(recording)
        activeCount += 1
        maxActiveCount = max(maxActiveCount, activeCount)
        return recording
    }
}

@MainActor
final class FakeValidator: VideoValidating {
    var result: Result<VideoInfo, Error> = .success(VideoInfo(durationSeconds: 3.2, pixelSize: PixelSize(width: 1662, height: 1080)))
    private(set) var validated: [URL] = []
    func validateVideo(at url: URL) async throws -> VideoInfo {
        validated.append(url)
        return try result.get()
    }
}

@MainActor
final class FakeClipboard: ClipboardWriting {
    var writeSucceeds = true
    var readable = true
    private(set) var writes: [URL] = []
    private(set) var current: [URL] = []
    var changeCount = 0

    func writeFileURL(_ url: URL) -> Bool {
        writes.append(url)
        guard writeSucceeds else { return false }
        current = [url]
        changeCount += 1
        return true
    }

    func snapshot() -> ClipboardSnapshot? {
        readable ? ClipboardSnapshot(changeCount: changeCount, fileURLs: current) : nil
    }

    /// The user copies something else.
    func replaceWithText() {
        current = []
        changeCount += 1
    }
}

final class FakeDisk: DiskSpaceChecking, @unchecked Sendable {
    var available: Int64? = 100_000_000_000
    func availableBytes(for url: URL) -> Int64? { available }
}

/// A clock tests can move forward.
@MainActor
final class TestClock {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    func advance(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
}

func makeTempDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("CokacRecorderTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@MainActor
func waitUntil(
    timeout: TimeInterval = 3,
    file: StaticString = #filePath,
    line: UInt = #line,
    _ condition: @MainActor () -> Bool
) async {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() {
        if Date() > deadline {
            XCTFail("Condition not met within \(timeout)s", file: file, line: line)
            return
        }
        try? await Task.sleep(nanoseconds: 5_000_000)
    }
}
