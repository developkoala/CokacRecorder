import AVFoundation
import Foundation
import OSLog
import QuickRecordCore
import ScreenCaptureKit

private let log = Logger(subsystem: "com.cokac.CokacRecorder", category: "Recording")

/// Records a display straight to MP4/H.264 with `SCRecordingOutput` (macOS 15+), PRD 6.4.
@MainActor
final class ScreenRecordingService: ScreenRecording {

    /// CokacRecorder's own windows (settings, onboarding, alerts, About), left out one by
    /// one rather than the whole app, so the click and key overlay (MouseIndicatorOverlay)
    /// is recorded.
    static func ownWindows(in content: SCShareableContent) -> [SCWindow] {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let overlays = MouseIndicatorOverlay.overlayWindowNumbers
        return content.windows.filter {
            $0.owningApplication?.processID == ownPID && !overlays.contains(Int($0.windowID))
        }
    }

    func startRecording(
        _ request: RecordingRequest,
        onInterruption: @escaping @MainActor (StopReason) -> Void
    ) async throws -> any ActiveRecording {
        // Steps 2–3: find the display and build the filter, excluding CokacRecorder's own windows.
        log.notice("Start: display \(request.displayID, privacy: .public), output \(request.outputSize.width, privacy: .public)x\(request.outputSize.height, privacy: .public) @\(request.framesPerSecond, privacy: .public)fps, codec \(request.codec.shortName, privacy: .public), system audio \(request.capturesSystemAudio, privacy: .public), microphone \(request.capturesMicrophone, privacy: .public)")
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            log.error("SCShareableContent failed: \(String(describing: error), privacy: .public)")
            throw Self.map(error)
        }
        log.notice("Shareable displays: \(content.displays.map { String($0.displayID) }.joined(separator: ","), privacy: .public)")
        guard let display = content.displays.first(where: { $0.displayID == request.displayID }) else {
            throw RecordingError.displayUnavailable
        }
        let filter = SCContentFilter(display: display, excludingWindows: Self.ownWindows(in: content))

        let configuration = SCStreamConfiguration()
        configuration.width = request.outputSize.width
        configuration.height = request.outputSize.height
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(request.framesPerSecond))
        configuration.showsCursor = request.showsCursor
        // Clicks and drags are drawn by MouseIndicatorOverlay; the system's own click
        // circle stays off so the two never show at once.
        configuration.showMouseClicks = false
        configuration.scalesToFit = true
        // Sound: the Mac's output (apps, browser) and, if chosen, the microphone. The
        // recording output writes them into the MP4 as AAC. CokacRecorder's own sounds
        // are left out.
        configuration.capturesAudio = request.capturesSystemAudio
        configuration.excludesCurrentProcessAudio = true
        configuration.sampleRate = 48_000
        configuration.channelCount = 2
        let microphoneAllowed = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        if request.capturesMicrophone && !microphoneAllowed {
            log.error("Microphone not recorded: permission is not granted")
        }
        configuration.captureMicrophone = request.capturesMicrophone && microphoneAllowed
        configuration.queueDepth = 6

        // Step 4: MP4 with the chosen codec (H.264 by default), after checking this Mac offers it.
        // SCRecordingOutput takes only the codec and file type; macOS picks the bit rate.
        let outputConfiguration = SCRecordingOutputConfiguration()
        outputConfiguration.outputURL = request.outputURL
        log.notice("Output types: \(outputConfiguration.availableOutputFileTypes.map(\.rawValue).joined(separator: ","), privacy: .public); codecs: \(outputConfiguration.availableVideoCodecTypes.map(\.rawValue).joined(separator: ","), privacy: .public)")
        guard outputConfiguration.availableOutputFileTypes.contains(.mp4) else {
            throw RecordingError.unsupportedFormat(L(ko: "MP4 파일 형식을 사용할 수 없음", en: "the MP4 file type is not available", ja: "MP4形式を使用できません", zh: "无法使用 MP4 格式"))
        }
        let codecs = outputConfiguration.availableVideoCodecTypes
        var codec = request.codec
        if codec == .hevc && !codecs.contains(.hevc) && codecs.contains(.h264) {
            // This Mac can't record HEVC: record H.264 instead of failing, within its frame limit.
            log.notice("HEVC not available; recording H.264")
            codec = .h264
            let size = OutputSizeCalculator.outputSize(source: request.outputSize, preset: .original, codec: .h264)
            configuration.width = size.width
            configuration.height = size.height
        }
        let codecType: AVVideoCodecType = codec == .hevc ? .hevc : .h264
        guard codecs.contains(codecType) else {
            let name = codec.shortName
            throw RecordingError.unsupportedFormat(L(ko: "\(name) 코덱을 사용할 수 없음", en: "the \(name) codec is not available", ja: "\(name)コーデックを使用できません", zh: "无法使用 \(name) 编码"))
        }
        outputConfiguration.outputFileType = .mp4
        outputConfiguration.videoCodecType = codecType

        // Step 5: attach the output and start.
        let session = RecordingSession(onInterruption: onInterruption)
        let stream = SCStream(filter: filter, configuration: configuration, delegate: session)
        let recordingOutput = SCRecordingOutput(configuration: outputConfiguration, delegate: session)
        do {
            // A screen output that drops frames: without one, SCStream logs a dropped
            // frame for every sample. The recording output does its own encoding.
            try stream.addStreamOutput(session.frameSink, type: .screen, sampleHandlerQueue: session.sampleQueue)
            if configuration.capturesAudio {
                try stream.addStreamOutput(session.frameSink, type: .audio, sampleHandlerQueue: session.sampleQueue)
            }
            if configuration.captureMicrophone {
                try stream.addStreamOutput(session.frameSink, type: .microphone, sampleHandlerQueue: session.sampleQueue)
            }
            try stream.addRecordingOutput(recordingOutput)
        } catch {
            log.error("Adding outputs failed: \(String(describing: error), privacy: .public)")
            throw RecordingError.startFailed(error.localizedDescription)
        }
        session.attach(stream: stream, output: recordingOutput, display: display)

        do {
            try await stream.startCapture()
            log.notice("startCapture returned; waiting for recordingOutputDidStartRecording")
        } catch {
            log.error("startCapture failed: \(String(describing: error), privacy: .public)")
            session.abandon()
            throw Self.map(error)
        }

        // Step 6: "recording" only once the output says it has started.
        do {
            try await session.waitUntilRecordingStarted()
        } catch {
            log.error("Recording output did not start: \(String(describing: error), privacy: .public)")
            session.cancel()
            throw Self.map(error)
        }
        log.notice("Recording started: \(request.outputSize.width)x\(request.outputSize.height) @\(request.framesPerSecond)fps")
        return session
    }

    static func map(_ error: Error) -> RecordingError {
        if let error = error as? RecordingError { return error }
        let nsError = error as NSError
        if nsError.domain == SCStreamErrorDomain, nsError.code == SCStreamError.Code.userDeclined.rawValue {
            return .permissionDenied
        }
        return .startFailed(nsError.localizedDescription)
    }
}

/// One capture session. Delegate callbacks arrive on ScreenCaptureKit's queues and
/// are moved to the main thread in order before any state changes.
@MainActor
final class RecordingSession: NSObject, ActiveRecording, SCStreamDelegate, SCRecordingOutputDelegate {
    struct NotStarted: LocalizedError {
        var errorDescription: String? { L(ko: "녹화가 시작되기 전에 종료되었습니다", en: "the recording ended before it started", ja: "録画が始まる前に終了しました", zh: "录制在开始前就结束了") }
    }
    struct Cancelled: LocalizedError {
        var errorDescription: String? { L(ko: "녹화가 취소되었습니다", en: "the recording was cancelled", ja: "録画がキャンセルされました", zh: "录制已取消") }
    }

    let frameSink = DiscardingStreamOutput()
    let sampleQueue = DispatchQueue(label: "com.cokac.CokacRecorder.samples", qos: .userInitiated)

    private let onInterruption: @MainActor (StopReason) -> Void
    private var stream: SCStream?
    private var recordingOutput: SCRecordingOutput?
    private var display: SCDisplay?
    private var didStart = false
    private var finishResult: Result<Void, Error>?
    private var stopRequested = false
    private var interruptionReported = false
    private var startWaiters: [CheckedContinuation<Void, Error>] = []
    private var finishWaiters: [CheckedContinuation<Void, Error>] = []

    init(onInterruption: @escaping @MainActor (StopReason) -> Void) {
        self.onInterruption = onInterruption
    }

    func attach(stream: SCStream, output: SCRecordingOutput, display: SCDisplay) {
        self.stream = stream
        self.recordingOutput = output
        self.display = display
    }

    /// The excluded windows were listed when recording started; a window of ours opened
    /// since (settings, an alert, About) would be recorded. Lists them again and updates
    /// the running stream's filter.
    func refreshExcludedWindows() {
        guard let stream, let display, !stopRequested else { return }
        Task { @MainActor in
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard self.stream === stream, !self.stopRequested else { return }
                let filter = SCContentFilter(display: display, excludingWindows: ScreenRecordingService.ownWindows(in: content))
                try await stream.updateContentFilter(filter)
            } catch {
                log.error("Updating the excluded windows failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    // MARK: ActiveRecording

    var recordedBytes: Int64? {
        recordingOutput.map { Int64($0.recordedFileSize) }
    }

    /// Step 7–8: stop the stream, then wait for the recording output's finish callback.
    /// The return of `stopCapture()` alone does not mean the file is complete.
    func stop() async throws {
        log.notice("Stop requested (finished already: \(self.finishResult != nil, privacy: .public))")
        stopRequested = true
        if finishResult == nil, let stream {
            do {
                try await stream.stopCapture()
            } catch {
                // Already stopped (for example after an interruption); the output
                // still reports finish or failure.
                log.notice("stopCapture threw: \(error.localizedDescription, privacy: .public)")
            }
        }
        try await waitUntilFinished()
        stream = nil
    }

    func cancel() {
        log.error("Recording cancelled (timeout)")
        stopRequested = true
        let stream = self.stream
        self.stream = nil
        if let stream {
            Task { try? await stream.stopCapture() }
        }
        resolveStart(.failure(Cancelled()))
        resolveFinish(.failure(Cancelled()))
    }

    /// startCapture failed: nothing to stop.
    func abandon() {
        stopRequested = true
        stream = nil
    }

    func waitUntilRecordingStarted() async throws {
        if didStart { return }
        if let finishResult {
            if case .failure(let error) = finishResult { throw error }
            throw NotStarted()
        }
        try await withCheckedThrowingContinuation { startWaiters.append($0) }
    }

    private func waitUntilFinished() async throws {
        if let finishResult { return try finishResult.get() }
        try await withCheckedThrowingContinuation { finishWaiters.append($0) }
    }

    // MARK: State changes (main thread)

    private func handleStarted() {
        log.notice("Delegate: recordingOutputDidStartRecording")
        guard finishResult == nil else { return }
        didStart = true
        resolveStart(.success(()))
    }

    private func handleFinished(_ result: Result<Void, Error>) {
        switch result {
        case .success: log.notice("Delegate: recordingOutputDidFinishRecording")
        case .failure(let error): log.error("Delegate: recordingOutput didFailWithError \(String(describing: error), privacy: .public)")
        }
        guard finishResult == nil else { return }  // duplicate callback
        finishResult = result
        if !didStart {
            if case .failure(let error) = result {
                resolveStart(.failure(error))
            } else {
                resolveStart(.failure(NotStarted()))
            }
        }
        resolveFinish(result)
        if !stopRequested, didStart {
            // The output ended without our stop (disk full, encoder error).
            let detail: String
            if case .failure(let error) = result { detail = error.localizedDescription } else { detail = L(ko: "출력 종료", en: "output ended", ja: "出力が終了しました", zh: "输出已结束") }
            reportInterruption(.streamStopped(detail))
        }
    }

    private func handleStreamStopped(_ error: Error) {
        log.error("Delegate: stream didStopWithError \(String(describing: error), privacy: .public)")
        guard !stopRequested else { return }
        if !didStart {
            resolveStart(.failure(error))
            return
        }
        reportInterruption(.streamStopped(error.localizedDescription))
    }

    private func reportInterruption(_ reason: StopReason) {
        guard !interruptionReported else { return }
        interruptionReported = true
        onInterruption(reason)
    }

    private func resolveStart(_ result: Result<Void, Error>) {
        let waiters = startWaiters
        startWaiters.removeAll()
        waiters.forEach { $0.resume(with: result) }
    }

    private func resolveFinish(_ result: Result<Void, Error>) {
        if finishResult == nil { finishResult = result }
        let waiters = finishWaiters
        finishWaiters.removeAll()
        waiters.forEach { $0.resume(with: result) }
    }

    // MARK: Delegates (ScreenCaptureKit queues)

    nonisolated func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.handleStarted() } }
    }

    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.handleFinished(.failure(error)) } }
    }

    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.handleFinished(.success(())) } }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.handleStreamStopped(error) } }
    }
}

/// Receives screen samples and drops them.
final class DiscardingStreamOutput: NSObject, SCStreamOutput {
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {}
}
