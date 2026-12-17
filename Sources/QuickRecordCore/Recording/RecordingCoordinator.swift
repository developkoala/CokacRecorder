import Foundation

public struct CoordinatorTiming: Sendable {
    public var startTimeout: TimeInterval = 10
    public var finalizeTimeout: TimeInterval = 20
    public var monitorInterval: TimeInterval = 1
    public var successFeedbackDuration: TimeInterval = 2
    public var failureDisplayDuration: TimeInterval = 5
    /// Starting needs this much free space on top of the stop limit set in settings
    /// (`AppSettings.minimumFreeBytes`): with the default 300 MB limit, 1.5 GB, as before
    /// the limit could be set.
    public var startHeadroomBytes: Int64 = 1_200_000_000

    public init() {}
}

public enum CopyResult: Equatable, Sendable {
    case copied
    case fileMissing
    case failed
}

/// The single path through which recording starts and stops (PRD 6.2–6.4).
/// Every transition, duplicate callback, timeout and stop request goes through here,
/// on the main actor.
@MainActor
public final class RecordingCoordinator {
    public private(set) var phase: RecordingPhase = .idle {
        didSet {
            if phase != oldValue { notifyChange() }
        }
    }

    /// Shown for `successFeedbackDuration` after a recording completes.
    public private(set) var feedback: CompletionFeedback? {
        didSet { if feedback != oldValue { notifyChange() } }
    }

    /// The most recent failure, kept for the menu until the next recording starts.
    public private(set) var lastError: RecordingError?

    /// Called for sound, notifications and alerts.
    public var onEvent: ((CoordinatorEvent) -> Void)?

    public let store: RecordingStore

    private let permission: ScreenCapturePermissionChecking
    private let displays: DisplayProviding
    private let recorder: ScreenRecording
    private let validator: VideoValidating
    private let clipboard: ClipboardWriting
    private let disk: DiskSpaceChecking
    private let settings: () -> AppSettings
    private let now: () -> Date
    private let timing: CoordinatorTiming

    private struct Active {
        let info: RecordingSessionInfo
        let handle: any ActiveRecording
        let url: URL
    }

    private var active: Active?
    /// Set when the free-space monitor stops a recording, reported once saving is done.
    private var pendingLowDiskStop: LowDiskSpaceStop?
    /// A sleep, lock or similar event that came while the recording was still starting:
    /// the recording stops as soon as it has started, instead of running on.
    private var stopAfterStart: StopReason?
    private var monitorTask: Task<Void, Never>?
    private var feedbackTask: Task<Void, Never>?
    private var failureTask: Task<Void, Never>?
    private var observers: [UUID: () -> Void] = [:]
    private var phaseWaiters: [CheckedContinuation<Void, Never>] = []

    public init(
        store: RecordingStore,
        permission: ScreenCapturePermissionChecking,
        displays: DisplayProviding,
        recorder: ScreenRecording,
        validator: VideoValidating,
        clipboard: ClipboardWriting,
        disk: DiskSpaceChecking = FileSystemDiskSpace(),
        settings: @escaping () -> AppSettings,
        now: @escaping () -> Date = Date.init,
        timing: CoordinatorTiming = CoordinatorTiming()
    ) {
        self.store = store
        self.permission = permission
        self.displays = displays
        self.recorder = recorder
        self.validator = validator
        self.clipboard = clipboard
        self.disk = disk
        self.settings = settings
        self.now = now
        self.timing = timing
    }

    // MARK: Observation

    /// Calls `observer` after every change to `phase` or `feedback`.
    @discardableResult
    public func addObserver(_ observer: @escaping () -> Void) -> UUID {
        let id = UUID()
        observers[id] = observer
        return id
    }

    public func removeObserver(_ id: UUID) {
        observers[id] = nil
    }

    private func notifyChange() {
        for observer in observers.values { observer() }
        let waiters = phaseWaiters
        phaseWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }

    /// Suspends until the phase or feedback changes.
    public func nextChange() async {
        await withCheckedContinuation { phaseWaiters.append($0) }
    }

    // MARK: Toggle

    /// The hotkey and the menu item both call this.
    @discardableResult
    public func toggle() -> ToggleResult {
        switch phase {
        case .idle, .failed:
            beginStart()
            return .starting
        case .recording:
            requestStop(.user)
            return .stopping
        case .preparing, .finalizing:
            onEvent?(.toggleIgnored(phase))
            return .ignoredBusy(phase)
        }
    }

    /// Stops a running recording because of a system event (sleep, lock, display change).
    /// Does nothing if not recording. A recording never resumes on its own afterwards.
    public func stopForSystemEvent(_ reason: StopReason) {
        if case .preparing = phase {
            stopAfterStart = reason
            return
        }
        requestStop(reason)
    }

    /// The display being recorded, if any.
    public var recordingDisplayID: UInt32? { active?.info.displayID }

    /// One of the app's own windows appeared while recording: keep it out of the video.
    public func refreshExcludedWindows() {
        guard phase.isRecording else { return }
        active?.handle.refreshExcludedWindows()
    }

    /// Size of the recording so far, for showing while recording; nil when not recording
    /// or before anything is written.
    public var recordedBytes: Int64? {
        guard phase.isRecording, let active else { return nil }
        if let bytes = active.handle.recordedBytes, bytes > 0 { return bytes }
        let size = store.fileSize(active.url)
        return size > 0 ? size : nil  // nothing written yet: show no size rather than "0 B"
    }

    // MARK: Start

    private func beginStart() {
        failureTask?.cancel()
        feedbackTask?.cancel()
        feedback = nil
        lastError = nil
        stopAfterStart = nil
        phase = .preparing
        Task { await performStart() }
    }

    private func performStart() async {
        let settings = settings()

        guard permission.hasScreenCaptureAccess() else {
            return fail(.permissionDenied)
        }

        if settings.autoCleanup {
            let plan = applyRetention(policy: settings.retentionPolicy)
            if !plan.isWithinLimit {
                return fail(.storageLimitExceeded(usedBytes: plan.remainingBytes, limitBytes: settings.maxStorageBytes))
            }
        }
        let requiredToStart = settings.minimumFreeBytes + timing.startHeadroomBytes
        if let free = freeBytes(), free < requiredToStart {
            return fail(.insufficientDiskSpace(availableBytes: free, requiredBytes: requiredToStart))
        }

        let cursor = displays.cursorLocation()
        guard let display = DisplayChooser.choose(
            cursorX: cursor.x,
            cursorY: cursor.y,
            displays: displays.displays(),
            primaryID: displays.primaryDisplayID()
        ) else {
            return fail(.noDisplay)
        }

        let outputSize = OutputSizeCalculator.outputSize(source: display.pixelSize, preset: settings.resolution, codec: settings.videoCodec)
        let startedAt = now()
        let url = store.makeInProgressURL(date: startedAt)
        let request = RecordingRequest(
            displayID: display.id,
            outputURL: url,
            outputSize: outputSize,
            framesPerSecond: settings.framesPerSecond,
            showsCursor: settings.showsCursor,
            showsMouseClicks: settings.showsMouseClicks,
            capturesSystemAudio: settings.recordsSystemAudio,
            capturesMicrophone: settings.recordsMicrophone,
            codec: settings.videoCodec
        )
        let sessionID = UUID()
        let recorder = self.recorder

        let handle: any ActiveRecording
        do {
            handle = try await MainActorTimeout.run(
                seconds: timing.startTimeout,
                operation: { [weak self] in
                    try await recorder.startRecording(request) { [weak self] reason in
                        self?.handleInterruption(reason, sessionID: sessionID)
                    }
                },
                onLateSuccess: { [weak self] lateHandle in
                    // Start finished after we gave up: release it and drop the file.
                    lateHandle.cancel()
                    self?.store.discard(url)
                }
            )
        } catch is MainActorTimeout.TimedOut {
            store.discard(url)
            return fail(.startTimedOut)
        } catch let error as RecordingError {
            store.discard(url)
            return fail(error)
        } catch {
            store.discard(url)
            return fail(.startFailed(String(describing: error)))
        }

        let info = RecordingSessionInfo(
            id: sessionID,
            startedAt: now(),
            displayID: display.id,
            pixelWidth: outputSize.width,
            pixelHeight: outputSize.height
        )
        active = Active(info: info, handle: handle, url: url)
        phase = .recording(info)
        onEvent?(.recordingStarted(info))
        startMonitor(sessionID: sessionID)
        if let reason = stopAfterStart {
            stopAfterStart = nil
            requestStop(reason)
        }
    }

    /// Watches free disk space while recording. There is no length limit: a recording
    /// runs until the user stops it (or the system does).
    private func startMonitor(sessionID: UUID) {
        monitorTask?.cancel()
        let interval = timing.monitorInterval
        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                guard let self, !Task.isCancelled else { return }
                guard self.active?.info.id == sessionID, self.phase.isRecording else { return }
                // Read every tick, so a limit changed during a recording applies at once.
                let limit = self.settings().minimumFreeBytes
                if let low = self.lowestFreeSpace(), low.bytes < limit {
                    self.pendingLowDiskStop = LowDiskSpaceStop(availableBytes: low.bytes, limitBytes: limit, volume: low.url)
                    self.requestStop(.lowDiskSpace)
                    return
                }
            }
        }
    }

    private func handleInterruption(_ reason: StopReason, sessionID: UUID) {
        guard let active, active.info.id == sessionID else { return }
        requestStop(reason)
    }

    // MARK: Stop

    private func requestStop(_ reason: StopReason) {
        guard phase.isRecording, let active else { return }
        monitorTask?.cancel()
        monitorTask = nil
        phase = .finalizing
        Task {
            await performStop(active, reason: reason)
            reportLowDiskStop()
        }
    }

    /// After a stop for low disk space: one event with the numbers and how saving went,
    /// for a window the user can't miss.
    private func reportLowDiskStop() {
        guard var stop = pendingLowDiskStop else { return }
        pendingLowDiskStop = nil
        if case .failed(let error) = phase {
            stop.saveError = error
        } else if let feedback, feedback.stopReason == .lowDiskSpace {
            stop.savedItem = feedback.item
            stop.savedURL = store.url(for: feedback.item)
        }
        onEvent?(.stoppedForLowDiskSpace(stop))
    }

    private func performStop(_ active: Active, reason: StopReason) async {
        let handle = active.handle
        var stopError: Error?
        do {
            try await MainActorTimeout.run(
                seconds: timing.finalizeTimeout,
                operation: { try await handle.stop() },
                onLateSuccess: { _ in }
            )
        } catch is MainActorTimeout.TimedOut {
            // The file may still be finished later; it stays in InProgress and
            // is validated (never copied) at next launch.
            handle.cancel()
            self.active = nil
            return fail(.finalizeTimedOut)
        } catch {
            // The output may still hold a valid partial file. Validation decides.
            stopError = error
        }
        self.active = nil

        let url = active.url
        let size = store.fileSize(url)
        guard FileManager.default.fileExists(atPath: url.path), size > 0 else {
            store.discard(url)
            if let stopError { return fail(Self.recordingError(stopError)) }
            return fail(.invalidOutput(L(ko: "파일이 비어 있습니다", en: "the file is empty", ja: "ファイルが空です", zh: "文件为空")))
        }

        let info: VideoInfo
        do {
            info = try await validator.validateVideo(at: url)
        } catch {
            store.discard(url)
            if let stopError { return fail(Self.recordingError(stopError)) }
            return fail(.invalidOutput(String(describing: error)))
        }

        let item: RecordingItem
        do {
            item = try store.commit(
                inProgressURL: url,
                createdAt: active.info.startedAt,
                durationSeconds: info.durationSeconds,
                pixelSize: info.pixelSize ?? PixelSize(width: active.info.pixelWidth, height: active.info.pixelHeight)
            )
        } catch {
            return fail(.fileOperationFailed(String(describing: error)))
        }

        let settings = settings()
        let kind: CompletionFeedback.Kind
        if settings.autoCopy {
            kind = copyToClipboard(item) ? .copied : .copyFailed
        } else {
            kind = .savedOnly
        }
        if settings.autoCleanup {
            applyRetention(policy: settings.retentionPolicy, alsoProtect: [item.id])
        }

        let completion = CompletionFeedback(kind: kind, item: store.item(id: item.id) ?? item, stopReason: reason)
        phase = .idle
        showFeedback(completion)
        onEvent?(.recordingCompleted(completion))
    }

    private static func recordingError(_ error: Error) -> RecordingError {
        (error as? RecordingError) ?? .recordingFailed(String(describing: error))
    }

    /// Waits for a running start or stop to finish, stopping a recording
    /// if there is one. For app termination.
    public func finishForTermination() async {
        while true {
            switch phase {
            case .idle, .failed:
                return
            case .recording:
                requestStop(.appTerminating)
            case .preparing, .finalizing:
                await nextChange()
            }
        }
    }

    // MARK: Feedback

    private func showFeedback(_ completion: CompletionFeedback) {
        feedbackTask?.cancel()
        feedback = completion
        let duration = timing.successFeedbackDuration
        feedbackTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            guard let self, !Task.isCancelled, self.feedback == completion else { return }
            self.feedback = nil
        }
    }

    private func fail(_ error: RecordingError) {
        monitorTask?.cancel()
        lastError = error
        phase = .failed(error)
        onEvent?(.failed(error))
        failureTask?.cancel()
        let duration = timing.failureDisplayDuration
        failureTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            guard let self, !Task.isCancelled, self.phase == .failed(error) else { return }
            self.phase = .idle
        }
    }

    // MARK: Clipboard and history

    private func copyToClipboard(_ item: RecordingItem) -> Bool {
        let url = store.url(for: item)
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        guard clipboard.writeFileURL(url) else { return false }
        store.markCopied(id: item.id, at: now())
        return true
    }

    /// Copies a recording again from the menu. A missing file leaves the clipboard alone.
    public func copy(_ item: RecordingItem) -> CopyResult {
        guard FileManager.default.fileExists(atPath: store.url(for: item).path) else {
            store.pruneMissingFiles()
            return .fileMissing
        }
        return copyToClipboard(item) ? .copied : .failed
    }

    public func setPinned(_ pinned: Bool, item: RecordingItem) {
        store.setPinned(pinned, id: item.id)
        notifyChange()
    }

    public func delete(_ item: RecordingItem) {
        store.delete(id: item.id)
        notifyChange()
    }

    /// Where finished recordings go: a folder the user chose, or nil for the default.
    /// Refused while a recording is being made or saved, so it lands in one folder.
    /// Recordings already saved stay in the folder they were saved in.
    public func setRecordingsFolder(_ folder: URL?) throws {
        guard phase.acceptsStart else { throw RecordingStore.FolderError.busy }
        try store.useRecordingsDirectory(folder)
        notifyChange()
    }

    /// Free space for a recording: it is written under the root (InProgress) and then
    /// moved to the recordings folder, which may be on another volume. The smaller one.
    private func freeBytes() -> Int64? {
        lowestFreeSpace()?.bytes
    }

    /// The fuller of the two places, and which one it is.
    private func lowestFreeSpace() -> (bytes: Int64, url: URL)? {
        [store.rootDirectory, store.recordingsDirectory]
            .compactMap { url in disk.availableBytes(for: url).map { (bytes: $0, url: url) } }
            .min { $0.bytes < $1.bytes }
    }

    @discardableResult
    public func applyRetention(policy: RetentionPolicy, alsoProtect: Set<UUID> = []) -> RetentionPolicy.Plan {
        let protected = ClipboardProtection.protectedIDs(
            items: store.items,
            directory: store.recordingsDirectory,
            clipboard: clipboard.snapshot(),
            now: now()
        ).union(alsoProtect)
        return store.applyRetention(policy, protectedIDs: protected, now: now())
    }

    // MARK: Launch recovery

    /// PRD 7: after a crash, files left in InProgress are validated; valid ones
    /// are kept as recovered recordings (never copied), invalid ones deleted.
    @discardableResult
    public func recoverInterruptedRecordings() async -> [RecordingItem] {
        guard phase.acceptsStart else { return [] }
        var recovered: [RecordingItem] = []
        for url in store.inProgressFiles() {
            guard store.fileSize(url) > 0 else {
                store.discard(url)
                continue
            }
            let info: VideoInfo
            do {
                info = try await validator.validateVideo(at: url)
            } catch {
                // Not a playable video: nothing to recover.
                store.discard(url)
                continue
            }
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            let created = (attributes?[.modificationDate] as? Date) ?? now()
            do {
                let item = try store.commit(
                    inProgressURL: url,
                    createdAt: created,
                    durationSeconds: info.durationSeconds,
                    pixelSize: info.pixelSize,
                    isRecovered: true
                )
                recovered.append(item)
            } catch {
                // A valid recording that can't be moved yet (folder full, unwritable or
                // gone): keep it in InProgress for the next launch rather than delete it.
                continue
            }
        }
        if !recovered.isEmpty {
            notifyChange()
            onEvent?(.recovered(recovered))
        }
        return recovered
    }
}

/// Races an operation against a timeout on the main actor without waiting for
/// the operation once the timeout wins. A result that arrives late goes to `onLateSuccess`.
enum MainActorTimeout {
    struct TimedOut: Error {}

    @MainActor
    private final class Gate<T: Sendable> {
        var continuation: CheckedContinuation<T, Error>?
        init(_ continuation: CheckedContinuation<T, Error>) { self.continuation = continuation }

        /// Returns false if already resumed.
        func succeed(_ value: T) -> Bool {
            guard let continuation else { return false }
            self.continuation = nil
            continuation.resume(returning: value)
            return true
        }

        func fail(_ error: Error) {
            guard let continuation else { return }
            self.continuation = nil
            continuation.resume(throwing: error)
        }
    }

    @MainActor
    static func run<T: Sendable>(
        seconds: TimeInterval,
        operation: @escaping @MainActor () async throws -> T,
        onLateSuccess: @escaping @MainActor (T) -> Void
    ) async throws -> T {
        var timer: Task<Void, Never>?
        defer { timer?.cancel() }
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
            let gate = Gate(continuation)
            Task { @MainActor in
                do {
                    let value = try await operation()
                    if !gate.succeed(value) { onLateSuccess(value) }
                } catch {
                    gate.fail(error)
                }
            }
            timer = Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
                guard !Task.isCancelled else { return }
                gate.fail(TimedOut())
            }
        }
    }
}
