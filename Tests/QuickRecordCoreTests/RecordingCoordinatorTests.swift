import Foundation
import XCTest
@testable import QuickRecordCore

@MainActor
final class Harness {
    let root: URL
    let store: RecordingStore
    let permission = FakePermission()
    let displays = FakeDisplays()
    let recorder = FakeRecorder()
    let validator = FakeValidator()
    let clipboard = FakeClipboard()
    let disk = FakeDisk()
    let clock = TestClock()
    var settings = AppSettings()
    var events: [CoordinatorEvent] = []
    let coordinator: RecordingCoordinator

    init(timing: CoordinatorTiming = Harness.fastTiming) throws {
        root = try makeTempDirectory()
        store = RecordingStore(rootDirectory: root)
        try store.load()
        let clock = self.clock
        weak var weakSelf: Harness?
        coordinator = RecordingCoordinator(
            store: store,
            permission: permission,
            displays: displays,
            recorder: recorder,
            validator: validator,
            clipboard: clipboard,
            disk: disk,
            settings: { MainActor.assumeIsolated { weakSelf?.settings ?? AppSettings() } },
            now: { MainActor.assumeIsolated { clock.now } },
            timing: timing
        )
        weakSelf = self
        coordinator.onEvent = { [weak self] in self?.events.append($0) }
    }

    static var fastTiming: CoordinatorTiming {
        var t = CoordinatorTiming()
        t.startTimeout = 0.5
        t.finalizeTimeout = 0.5
        t.monitorInterval = 0.02
        t.successFeedbackDuration = 0.1
        t.failureDisplayDuration = 0.1
        return t
    }

    func waitForPhase(_ phase: RecordingPhase, file: StaticString = #filePath, line: UInt = #line) async {
        await waitUntil(file: file, line: line) { self.coordinator.phase == phase }
    }

    func waitForRecording(file: StaticString = #filePath, line: UInt = #line) async {
        await waitUntil(file: file, line: line) { self.coordinator.phase.isRecording }
    }

    func waitForIdleOrFailed(file: StaticString = #filePath, line: UInt = #line) async {
        await waitUntil(file: file, line: line) { self.coordinator.phase.acceptsStart }
    }

    /// Records once from start to a finished file.
    func recordOnce() async {
        XCTAssertEqual(coordinator.toggle(), .starting)
        await waitForRecording()
        XCTAssertEqual(coordinator.toggle(), .stopping)
        await waitForIdleOrFailed()
    }

    var lastFailure: RecordingError? {
        if case .failed(let e) = coordinator.phase { return e }
        return nil
    }
}

@MainActor
final class RecordingCoordinatorTests: XCTestCase {

    func testHappyPathRecordsValidatesMovesAndCopiesFileURL() async throws {
        let h = try Harness()
        var phases: [RecordingPhase] = []
        h.coordinator.addObserver { phases.append(h.coordinator.phase) }

        XCTAssertEqual(h.coordinator.toggle(), .starting)
        XCTAssertEqual(h.coordinator.phase, .preparing)
        await h.waitForRecording()
        XCTAssertEqual(h.coordinator.toggle(), .stopping)
        XCTAssertEqual(h.coordinator.phase, .finalizing)
        await h.waitForPhase(.idle)

        // Phase order follows PRD 6.3.
        let names = phases.map { p -> String in
            switch p {
            case .idle: return "idle"
            case .preparing: return "preparing"
            case .recording: return "recording"
            case .finalizing: return "finalizing"
            case .failed: return "failed"
            }
        }
        let collapsed = names.reduce(into: [String]()) { if $0.last != $1 { $0.append($1) } }
        XCTAssertEqual(collapsed, ["preparing", "recording", "finalizing", "idle"])

        // The file left InProgress and lives in Recordings.
        XCTAssertEqual(h.store.items.count, 1)
        let item = try XCTUnwrap(h.store.items.first)
        let finalURL = h.store.url(for: item)
        XCTAssertTrue(FileManager.default.fileExists(atPath: finalURL.path))
        XCTAssertTrue(h.store.inProgressFiles().isEmpty)
        XCTAssertTrue(item.fileName.hasPrefix("CokacRecorder_"))
        XCTAssertTrue(item.fileName.hasSuffix(".mp4"))
        XCTAssertEqual(item.sizeBytes, 1024)

        // The validator saw the in-progress file before it moved, and the clipboard got the final URL.
        XCTAssertEqual(h.validator.validated.count, 1)
        XCTAssertEqual(h.validator.validated.first?.deletingLastPathComponent().lastPathComponent, "InProgress")
        XCTAssertEqual(h.clipboard.writes, [finalURL])
        XCTAssertNotNil(h.store.items.first?.lastCopiedAt)

        XCTAssertEqual(h.coordinator.feedback?.kind, .copied)
        XCTAssertEqual(h.coordinator.feedback?.stopReason, .user)
        await waitUntil { h.coordinator.feedback == nil }  // success indicator clears by itself

        let request = try XCTUnwrap(h.recorder.requests.first)
        XCTAssertEqual(request.framesPerSecond, 30)
        XCTAssertTrue(request.showsCursor)
        XCTAssertTrue(request.showsMouseClicks, "click and drag indicator is on by default")
        XCTAssertTrue(request.capturesSystemAudio, "system sound is recorded by default")
        XCTAssertFalse(request.capturesMicrophone, "the microphone is off by default")
        XCTAssertEqual(request.codec, .h264, "H.264 by default")
        XCTAssertEqual(request.outputSize, PixelSize(width: 1662, height: 1080))
    }

    func testTogglesDuringPreparingAndFinalizingAreIgnored() async throws {
        let h = try Harness()
        h.recorder.startBehavior = .delay(seconds: 0.15)
        h.coordinator.toggle()
        XCTAssertEqual(h.coordinator.toggle(), .ignoredBusy(.preparing))
        XCTAssertEqual(h.coordinator.toggle(), .ignoredBusy(.preparing))
        await h.waitForRecording()
        XCTAssertEqual(h.recorder.requests.count, 1)

        h.recorder.recordings[0].stopBehavior = .finish(bytes: 10)
        h.coordinator.toggle()
        XCTAssertEqual(h.coordinator.toggle(), .ignoredBusy(.finalizing))
        await h.waitForPhase(.idle)
        XCTAssertEqual(h.recorder.recordings[0].stopCalls, 1)
        XCTAssertEqual(h.events.filter { if case .toggleIgnored = $0 { return true }; return false }.count, 3)
    }

    func testPermissionDeniedDoesNotRecordOrTouchClipboard() async throws {
        let h = try Harness()
        h.permission.granted = false
        h.coordinator.toggle()
        await h.waitForIdleOrFailed()
        XCTAssertEqual(h.lastFailure, .permissionDenied)
        XCTAssertTrue(h.recorder.requests.isEmpty)
        XCTAssertTrue(h.clipboard.writes.isEmpty)
        XCTAssertTrue(h.lastFailure?.needsPermissionGuidance ?? false)
        // failed → idle after the display period.
        await h.waitForPhase(.idle)
        XCTAssertEqual(h.coordinator.lastError, .permissionDenied)
    }

    func testFailedStateAcceptsANewStart() async throws {
        let h = try Harness(timing: { var t = Harness.fastTiming; t.failureDisplayDuration = 10; return t }())
        h.permission.granted = false
        h.coordinator.toggle()
        await h.waitForIdleOrFailed()
        XCTAssertEqual(h.lastFailure, .permissionDenied)
        h.permission.granted = true
        XCTAssertEqual(h.coordinator.toggle(), .starting)
        await h.waitForRecording()
        XCTAssertNil(h.coordinator.lastError)
    }

    func testInvalidVideoIsDeletedAndNotCopied() async throws {
        let h = try Harness()
        h.validator.result = .failure(FakeError(message: "no video track"))
        await h.recordOnce()
        guard case .invalidOutput = h.lastFailure else { return XCTFail("\(h.coordinator.phase)") }
        XCTAssertTrue(h.clipboard.writes.isEmpty)
        XCTAssertTrue(h.store.items.isEmpty)
        XCTAssertTrue(h.store.inProgressFiles().isEmpty)
    }

    func testZeroByteFileIsNotCopiedOrValidated() async throws {
        let h = try Harness()
        h.recorder.stopBehavior = .finishEmpty
        await h.recordOnce()
        guard case .invalidOutput = h.lastFailure else { return XCTFail("\(h.coordinator.phase)") }
        XCTAssertTrue(h.validator.validated.isEmpty)
        XCTAssertTrue(h.clipboard.writes.isEmpty)
        XCTAssertTrue(h.store.inProgressFiles().isEmpty)
    }

    func testRecordingOutputFailureWithNoFileFails() async throws {
        let h = try Harness()
        h.recorder.stopBehavior = .fail
        await h.recordOnce()
        guard case .recordingFailed = h.lastFailure else { return XCTFail("\(h.coordinator.phase)") }
        XCTAssertTrue(h.clipboard.writes.isEmpty)
    }

    func testFinalizeTimeoutCancelsStreamAndDoesNotCopy() async throws {
        let h = try Harness()
        h.recorder.stopBehavior = .hang
        await h.recordOnce()
        XCTAssertEqual(h.lastFailure, .finalizeTimedOut)
        XCTAssertEqual(h.recorder.recordings.first?.cancelCalls, 1)
        XCTAssertTrue(h.clipboard.writes.isEmpty)
        XCTAssertTrue(h.validator.validated.isEmpty)
    }

    func testStartTimeoutFailsAndLateStartIsCancelled() async throws {
        let h = try Harness()
        h.recorder.startBehavior = .delay(seconds: 0.8)  // longer than the 0.5 s timeout
        h.coordinator.toggle()
        await h.waitForIdleOrFailed()
        XCTAssertEqual(h.lastFailure, .startTimedOut)
        await waitUntil { h.recorder.recordings.first?.cancelCalls == 1 }
        XCTAssertFalse(h.coordinator.phase.isRecording)
    }

    func testStartErrorIsReported() async throws {
        let h = try Harness()
        h.recorder.startBehavior = .fail(RecordingError.unsupportedFormat("mp4"))
        h.coordinator.toggle()
        await h.waitForIdleOrFailed()
        XCTAssertEqual(h.lastFailure, .unsupportedFormat("mp4"))
        XCTAssertTrue(h.store.inProgressFiles().isEmpty)
    }

    func testInterruptionFinishesAndCopiesValidFile() async throws {
        let h = try Harness()
        h.coordinator.toggle()
        await h.waitForRecording()
        h.recorder.recordings[0].interrupt(.displayDisconnected)
        await h.waitForPhase(.idle)
        XCTAssertEqual(h.coordinator.feedback?.kind, .copied)
        XCTAssertEqual(h.coordinator.feedback?.stopReason, .displayDisconnected)
        XCTAssertEqual(h.clipboard.writes.count, 1)
    }

    func testInterruptionFromOldSessionIsIgnored() async throws {
        let h = try Harness()
        await h.recordOnce()
        let old = h.recorder.recordings[0]
        h.coordinator.toggle()
        await h.waitForRecording()
        old.interrupt(.systemSleep)
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(h.coordinator.phase.isRecording)
    }

    func testSystemEventWhileStartingStopsOnceStarted() async throws {
        let h = try Harness()
        h.recorder.startBehavior = .delay(seconds: 0.3)
        h.coordinator.toggle()
        XCTAssertEqual(h.coordinator.phase, .preparing)
        h.coordinator.stopForSystemEvent(.screenLocked)
        await h.waitForPhase(.idle)
        XCTAssertEqual(h.coordinator.feedback?.stopReason, .screenLocked, "the lock is not dropped")
        XCTAssertEqual(h.recorder.recordings.first?.stopCalls, 1)
        XCTAssertEqual(h.recorder.requests.count, 1)
    }

    func testSystemEventStopsAndDoesNotRestart() async throws {
        let h = try Harness()
        h.coordinator.toggle()
        await h.waitForRecording()
        h.coordinator.stopForSystemEvent(.screenLocked)
        await h.waitForPhase(.idle)
        XCTAssertEqual(h.coordinator.feedback?.stopReason, .screenLocked)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(h.coordinator.phase, .idle)
        XCTAssertEqual(h.recorder.requests.count, 1)
        // Does nothing when idle.
        h.coordinator.stopForSystemEvent(.systemSleep)
        XCTAssertEqual(h.coordinator.phase, .idle)
    }

    func testRecordingHasNoLengthLimit() async throws {
        let h = try Harness()
        h.coordinator.toggle()
        await h.waitForRecording()
        h.clock.advance(24 * 3600)                      // a day later
        try await Task.sleep(nanoseconds: 100_000_000)  // several monitor ticks
        XCTAssertTrue(h.coordinator.phase.isRecording, "only the user (or the system) stops a recording")
        h.coordinator.toggle()
        await h.waitForPhase(.idle)
        XCTAssertEqual(h.coordinator.feedback?.stopReason, .user)
    }

    func testLowDiskWhileRecordingStops() async throws {
        let h = try Harness()
        h.coordinator.toggle()
        await h.waitForRecording()
        h.disk.available = 100_000_000
        await h.waitForPhase(.idle)
        XCTAssertEqual(h.coordinator.feedback?.stopReason, .lowDiskSpace)
    }

    func testLowDiskStopReportsTheNumbersAndTheSavedRecording() async throws {
        let h = try Harness()
        h.coordinator.toggle()
        await h.waitForRecording()
        h.disk.available = 100_000_000
        await h.waitForPhase(.idle)
        await waitUntil { h.events.contains { if case .stoppedForLowDiskSpace = $0 { return true } else { return false } } }
        guard case .stoppedForLowDiskSpace(let stop)? = h.events.last else { return XCTFail("\(h.events)") }
        XCTAssertEqual(stop.availableBytes, 100_000_000)
        XCTAssertEqual(stop.limitBytes, 300_000_000, "the default limit")
        XCTAssertNotNil(stop.savedItem)
        XCTAssertEqual(stop.savedURL, stop.savedItem.map { h.coordinator.store.url(for: $0) })
        XCTAssertNil(stop.saveError)
    }

    func testFreeSpaceLimitComesFromSettings() async throws {
        let h = try Harness()
        h.settings.minimumFreeBytes = 2_000_000_000
        h.disk.available = 3_000_000_000             // below 2 GB + headroom: refused
        h.coordinator.toggle()
        await h.waitForIdleOrFailed()
        guard case .insufficientDiskSpace(_, let required) = h.lastFailure else { return XCTFail("\(h.coordinator.phase)") }
        XCTAssertEqual(required, 2_000_000_000 + CoordinatorTiming().startHeadroomBytes)

        h.disk.available = 5_000_000_000
        h.coordinator.toggle()
        await h.waitForRecording()
        h.disk.available = 1_500_000_000             // above the old 300 MB, below the new limit
        await h.waitForPhase(.idle)
        XCTAssertEqual(h.coordinator.feedback?.stopReason, .lowDiskSpace)
    }

    func testUserStopSendsNoLowDiskEvent() async throws {
        let h = try Harness()
        h.coordinator.toggle()
        await h.waitForRecording()
        h.coordinator.toggle()
        await h.waitForPhase(.idle)
        XCTAssertFalse(h.events.contains { if case .stoppedForLowDiskSpace = $0 { return true } else { return false } })
    }

    func testInsufficientDiskRefusesToStart() async throws {
        let h = try Harness()
        h.disk.available = 500_000_000
        h.coordinator.toggle()
        await h.waitForIdleOrFailed()
        guard case .insufficientDiskSpace = h.lastFailure else { return XCTFail("\(h.coordinator.phase)") }
        XCTAssertTrue(h.recorder.requests.isEmpty)
    }

    func testAutoCopyOffSavesWithoutTouchingClipboard() async throws {
        let h = try Harness()
        h.settings.autoCopy = false
        await h.recordOnce()
        XCTAssertEqual(h.coordinator.phase, .idle)
        XCTAssertEqual(h.coordinator.feedback?.kind, .savedOnly)
        XCTAssertTrue(h.clipboard.writes.isEmpty)
        XCTAssertEqual(h.store.items.count, 1)
    }

    func testClipboardFailureKeepsFileAndAllowsRecopy() async throws {
        let h = try Harness()
        h.clipboard.writeSucceeds = false
        await h.recordOnce()
        XCTAssertEqual(h.coordinator.phase, .idle)
        XCTAssertEqual(h.coordinator.feedback?.kind, .copyFailed)
        let item = try XCTUnwrap(h.store.items.first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: h.store.url(for: item).path))
        XCTAssertNil(item.lastCopiedAt)

        h.clipboard.writeSucceeds = true
        XCTAssertEqual(h.coordinator.copy(item), .copied)
        XCTAssertEqual(h.clipboard.current, [h.store.url(for: item)])
    }

    func testRecordedBytesWhileRecording() async throws {
        let h = try Harness()
        XCTAssertNil(h.coordinator.recordedBytes, "not recording")
        _ = h.coordinator.toggle()
        await h.waitForRecording()
        let recording = try XCTUnwrap(h.recorder.recordings.last)
        recording.bytesSoFar = 5_000
        XCTAssertEqual(h.coordinator.recordedBytes, 5_000, "the recording output's count")
        recording.bytesSoFar = nil
        try Data(repeating: 1, count: 300).write(to: recording.request.outputURL)
        XCTAssertEqual(h.coordinator.recordedBytes, 300, "the file's size when the output can't say")
        _ = h.coordinator.toggle()
        await h.waitForPhase(.idle)
        XCTAssertNil(h.coordinator.recordedBytes, "not recording any more")
    }

    func testNewestExistingURLSkipsMissingFiles() async throws {
        let h = try Harness()
        XCTAssertNil(h.store.newestExistingURL, "no recordings yet")
        await h.recordOnce()
        h.clock.advance(60)
        await h.recordOnce()
        let newest = try XCTUnwrap(h.store.items.first)
        let older = try XCTUnwrap(h.store.items.last)
        XCTAssertNotEqual(newest.id, older.id)
        XCTAssertEqual(h.store.newestExistingURL, h.store.url(for: newest))
        try FileManager.default.removeItem(at: h.store.url(for: newest))
        XCTAssertEqual(h.store.newestExistingURL, h.store.url(for: older), "a deleted newest file is skipped")
    }

    func testRecopyOfDeletedFileLeavesClipboardAlone() async throws {
        let h = try Harness()
        await h.recordOnce()
        let item = try XCTUnwrap(h.store.items.first)
        h.clipboard.replaceWithText()
        try FileManager.default.removeItem(at: h.store.url(for: item))
        let writesBefore = h.clipboard.writes.count
        XCTAssertEqual(h.coordinator.copy(item), .fileMissing)
        XCTAssertEqual(h.clipboard.writes.count, writesBefore)
        XCTAssertTrue(h.store.items.isEmpty)
    }

    func testStorageFullOfProtectedItemsRefusesToStart() async throws {
        let h = try Harness()
        h.settings.maxStorageBytes = AppSettings.gigabyte
        h.recorder.stopBehavior = .finish(bytes: 2048)
        await h.recordOnce()
        let item = try XCTUnwrap(h.store.items.first)
        h.coordinator.setPinned(true, item: item)
        // Pretend the pinned file is large by editing its metadata.
        try rewriteSize(of: item, to: 2 * AppSettings.gigabyte, in: h)

        h.coordinator.toggle()
        await h.waitForIdleOrFailed()
        guard case .storageLimitExceeded = h.lastFailure else { return XCTFail("\(h.coordinator.phase)") }
        XCTAssertEqual(h.store.items.count, 1, "pinned item must not be deleted")
    }

    func testRetentionDeletesOldUnprotectedRecordingsBeforeStart() async throws {
        let h = try Harness()
        h.settings.autoCopy = false
        await h.recordOnce()
        let old = try XCTUnwrap(h.store.items.first)
        h.clock.advance(8 * 86_400)
        await h.recordOnce()
        XCTAssertEqual(h.store.items.count, 1)
        XCTAssertNotEqual(h.store.items.first?.id, old.id)
    }

    func testRetentionKeepsRecordingStillOnClipboard() async throws {
        let h = try Harness()
        await h.recordOnce()
        let onClipboard = try XCTUnwrap(h.store.items.first)
        h.clock.advance(8 * 86_400)  // older than 7 days and past the copy grace period
        h.settings.autoCopy = false
        await h.recordOnce()
        XCTAssertNotNil(h.store.item(id: onClipboard.id), "file on the clipboard must survive cleanup")

        h.clipboard.replaceWithText()
        h.clock.advance(1)
        await h.recordOnce()
        XCTAssertNil(h.store.item(id: onClipboard.id), "removed once the clipboard moved on and grace passed")
    }

    func testAutoCleanupOffKeepsOldRecordingsAndNeverBlocks() async throws {
        let h = try Harness()
        h.settings.autoCleanup = false
        h.settings.autoCopy = false
        h.settings.maxStorageBytes = AppSettings.gigabyte
        await h.recordOnce()
        let old = try XCTUnwrap(h.store.items.first)
        try rewriteSize(of: old, to: 2 * AppSettings.gigabyte, in: h)  // over the limit
        h.clock.advance(30 * 86_400)                                     // and far past the period
        await h.recordOnce()
        XCTAssertEqual(h.coordinator.phase, .idle, "not refused for the storage limit")
        XCTAssertNotNil(h.store.item(id: old.id), "nothing deleted automatically")
        XCTAssertEqual(h.store.items.count, 2)
    }

    func testFiftyRepeatedRecordingsNeverOverlap() async throws {
        let h = try Harness()
        h.settings.autoCopy = false
        for _ in 0..<50 {
            await h.recordOnce()
            XCTAssertEqual(h.coordinator.phase, .idle)
        }
        XCTAssertEqual(h.recorder.requests.count, 50)
        XCTAssertEqual(h.recorder.maxActiveCount, 1)
        XCTAssertEqual(h.store.items.count, 50)
        XCTAssertEqual(Set(h.store.items.map(\.fileName)).count, 50)
        XCTAssertTrue(h.recorder.recordings.allSatisfy { $0.stopCalls == 1 })
    }

    func testFinishForTerminationStopsAndSaves() async throws {
        let h = try Harness()
        h.coordinator.toggle()
        await h.waitForRecording()
        await h.coordinator.finishForTermination()
        XCTAssertEqual(h.coordinator.phase, .idle)
        XCTAssertEqual(h.coordinator.feedback?.stopReason, .appTerminating)
        XCTAssertEqual(h.store.items.count, 1)
    }

    func testFinishForTerminationWaitsForPreparing() async throws {
        let h = try Harness()
        h.recorder.startBehavior = .delay(seconds: 0.1)
        h.coordinator.toggle()
        await h.coordinator.finishForTermination()
        XCTAssertTrue(h.coordinator.phase.acceptsStart)
        XCTAssertEqual(h.recorder.recordings.first?.stopCalls, 1)
    }

    func testRecoveryKeepsValidFilesWithoutCopyingAndDeletesInvalidOnes() async throws {
        let h = try Harness()
        let good = h.store.inProgressDirectory.appendingPathComponent("CokacRecorder_good.mp4")
        let empty = h.store.inProgressDirectory.appendingPathComponent("CokacRecorder_empty.mp4")
        try Data(repeating: 1, count: 100).write(to: good)
        try Data().write(to: empty)

        let recovered = await h.coordinator.recoverInterruptedRecordings()
        XCTAssertEqual(recovered.count, 1)
        XCTAssertTrue(recovered[0].isRecovered)
        XCTAssertTrue(h.clipboard.writes.isEmpty)
        XCTAssertTrue(h.store.inProgressFiles().isEmpty)

        let bad = h.store.inProgressDirectory.appendingPathComponent("CokacRecorder_bad.mp4")
        try Data(repeating: 1, count: 100).write(to: bad)
        h.validator.result = .failure(FakeError(message: "corrupt"))
        let none = await h.coordinator.recoverInterruptedRecordings()
        XCTAssertTrue(none.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: bad.path))
    }

    func testChoosesDisplayUnderCursorAndScalesOutput() async throws {
        let h = try Harness()
        h.displays.list = [
            DisplayInfo(id: 1, x: 0, y: 0, width: 1512, height: 982, backingScale: 2),
            DisplayInfo(id: 2, x: 1512, y: 0, width: 1440, height: 2560, backingScale: 1),  // portrait
        ]
        h.displays.cursor = (2000, 1000)
        h.coordinator.toggle()
        await h.waitForRecording()
        XCTAssertEqual(h.recorder.requests.first?.displayID, 2)
        XCTAssertEqual(h.recorder.requests.first?.outputSize, PixelSize(width: 1080, height: 1920))
        XCTAssertEqual(h.coordinator.recordingDisplayID, 2)
    }

    private func rewriteSize(of item: RecordingItem, to size: Int64, in h: Harness) throws {
        let historyURL = h.root.appendingPathComponent("history.json")
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        var items = try decoder.decode([RecordingItem].self, from: Data(contentsOf: historyURL))
        for i in items.indices where items[i].id == item.id { items[i].sizeBytes = size }
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(items).write(to: historyURL)
        try h.store.load()
    }
}
