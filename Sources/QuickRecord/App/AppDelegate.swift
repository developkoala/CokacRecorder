import AppKit
import AVFoundation
import OSLog
import QuickRecordCore
import SwiftUI

private let log = Logger(subsystem: "com.cokac.CokacRecorder", category: "App")

/// Builds the services, wires the hotkey to the coordinator and owns the windows.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settingsStore = SettingsStore()
    private let permission = PermissionService()
    private let hotkeys = HotkeyService()
    private var gate = HotkeyToggleGate()

    private var coordinator: RecordingCoordinator!
    private var statusItem: StatusItemController!
    private var feedback: FeedbackService!
    private var systemEvents: SystemEventMonitor!
    private var mouseOverlay: MouseIndicatorOverlay!
    private var settingsModel: SettingsModel!
    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?
    private var lowDiskWindow: NSWindow?
    private var waitingForPIDs = Set<pid_t>()
    private var instanceObservers: [(NotificationCenter, NSObjectProtocol)] = []

    /// Posted by a running CokacRecorder that was asked to quit and stayed (the user chose
    /// Cancel while recording), so the newer instance waiting for it exits instead.
    static let terminationCancelled = Notification.Name("com.cokac.CokacRecorder.terminationCancelled")

    func applicationDidFinishLaunching(_ notification: Notification) {
        log.notice("Launched (bundle: \(Bundle.main.bundleIdentifier ?? "none", privacy: .public), screen permission: \(CGPreflightScreenCaptureAccess(), privacy: .public))")
        let others = otherInstances()
        if others.isEmpty {
            startUp()
            return
        }
        // One CokacRecorder at a time, and the newest wins: "Quit & Reopen", our relaunch
        // and a newly built copy all start while an older instance runs or is quitting.
        // Ask it to quit and start when the system reports it terminated — no timer.
        waitingForPIDs = Set(others.map(\.processIdentifier))
        log.notice("Waiting for \(others.count, privacy: .public) running instance(s) to quit")
        let workspace = NSWorkspace.shared.notificationCenter
        let terminated = workspace.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let pid = app.processIdentifier
            MainActor.assumeIsolated { self?.otherInstanceTerminated(pid) }
        }
        let distributed = DistributedNotificationCenter.default()
        let cancelled = distributed.addObserver(forName: Self.terminationCancelled, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                log.notice("The running instance stayed open; exiting")
                NSApp.terminate(nil)
            }
        }
        instanceObservers = [(workspace, terminated), (distributed, cancelled)]
        for app in others {
            app.terminate()
        }
    }

    private func otherInstanceTerminated(_ pid: pid_t) {
        guard waitingForPIDs.remove(pid) != nil, waitingForPIDs.isEmpty else { return }
        for (center, token) in instanceObservers { center.removeObserver(token) }
        instanceObservers.removeAll()
        log.notice("Previous instance quit; starting")
        startUp()
    }

    private func startUp() {
        let root = RecordingStore.defaultRootDirectory()
        if RecordingStore.migrateLegacyRoot(to: root) {
            log.notice("Moved recordings from the QuickRecord folder")
        }
        let store = RecordingStore(rootDirectory: root)
        do {
            try store.load()
        } catch {
            log.error("Could not prepare storage: \(error.localizedDescription, privacy: .public)")
        }
        // The folder chosen in settings. If it is gone (an unplugged drive), recordings go
        // to the default folder for now; the setting is kept, so the folder is used again
        // after it comes back and the app restarts, or when it is chosen again.
        if let path = self.settingsStore.settings.recordingsFolderPath {
            do {
                try store.useRecordingsDirectory(URL(fileURLWithPath: path, isDirectory: true))
            } catch {
                log.error("Recordings folder not used, saving to the default folder: \(String(describing: error), privacy: .public)")
            }
        }

        let settingsStore = self.settingsStore
        coordinator = RecordingCoordinator(
            store: store,
            permission: permission,
            displays: DisplaySelectionService(),
            recorder: ScreenRecordingService(),
            validator: VideoValidator(),
            clipboard: ClipboardService(),
            settings: { settingsStore.settings }
        )
        feedback = FeedbackService(settings: settingsStore)
        coordinator.onEvent = { [weak self] event in self?.handle(event) }

        statusItem = StatusItemController(
            coordinator: coordinator,
            settings: settingsStore,
            actions: .init(
                toggle: { [weak self] in self?.toggle() },
                openSettings: { [weak self] in self?.showSettings() },
                openPermissionHelp: { [weak self] in self?.showOnboarding() },
                quit: { NSApp.terminate(nil) }
            )
        )

        settingsModel = SettingsModel(
            store: settingsStore,
            coordinator: coordinator,
            hotkeys: hotkeys,
            permission: permission,
            feedback: feedback
        )
        settingsModel.onHotkeyRegistered = { [weak self] in self?.statusItem.hotkeyProblem = nil }

        hotkeys.onPress = { [weak self] in
            guard let self else { return }
            if self.gate.keyDown() {
                self.toggle()
            } else {
                log.notice("Hotkey press ignored: key still held (auto-repeat)")
            }
        }
        hotkeys.onRelease = { [weak self] in self?.gate.keyUp() }
        registerHotkey()

        mouseOverlay = MouseIndicatorOverlay(coordinator: coordinator, settings: settingsStore)
        // The key display is on but this build has no Input Monitoring yet (a rebuild
        // resets it): ask now, at launch, rather than in the middle of a recording.
        if settingsStore.settings.showsKeystrokes, !CGPreflightListenEventAccess() {
            CGRequestListenEventAccess()
        }
        if settingsStore.settings.recordsMicrophone, AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
        }
        systemEvents = SystemEventMonitor(coordinator: coordinator)
        systemEvents.start()

        Task { [weak self] in
            guard let self else { return }
            await self.coordinator.recoverInterruptedRecordings()
            if settingsStore.settings.autoCleanup {
                self.coordinator.applyRetention(policy: settingsStore.settings.retentionPolicy)
            }
        }

        if !settingsStore.settings.hasCompletedOnboarding {
            showOnboarding()
        }
    }

    // MARK: Recording

    private func toggle() {
        let result = coordinator.toggle()
        log.notice("Toggle: \(String(describing: result), privacy: .public)")
    }

    private func handle(_ event: CoordinatorEvent) {
        switch event {
        case .recordingStarted:
            log.notice("Recording started")
            feedback.recordingStarted()
        case .recordingCompleted(let completion):
            log.notice("Recording completed: \(String(describing: completion.kind), privacy: .public), reason \(String(describing: completion.stopReason), privacy: .public), \(completion.item.durationText, privacy: .public), \(completion.item.sizeBytes, privacy: .public) bytes")
            feedback.recordingCompleted(completion)
        case .failed(let error):
            log.error("Recording failed: \(String(describing: error), privacy: .public)")
            feedback.failed(error)
            if error.needsPermissionGuidance {
                // Ask macOS first: this adds CokacRecorder to the Screen Recording list and,
                // the first time, shows the system prompt. Then show our guidance; the user
                // asked to record, so the focus change is worth it.
                permission.requestAccess()
                showOnboarding()
            }
        case .toggleIgnored(let phase):
            log.notice("Toggle ignored while \(String(describing: phase), privacy: .public)")
            feedback.busy()
        case .recovered(let items):
            log.notice("Recovered \(items.count, privacy: .public) interrupted recording(s)")
            feedback.recovered(count: items.count)
        case .stoppedForLowDiskSpace(let stop):
            log.error("Stopped for low disk space: \(stop.availableBytes, privacy: .public) bytes free, limit \(stop.limitBytes, privacy: .public), saved \(stop.savedItem != nil, privacy: .public)")
            showLowDiskSpace(stop)
        }
    }

    private func registerHotkey() {
        do {
            try hotkeys.register(settingsStore.settings.hotkey)
            statusItem.hotkeyProblem = nil
            gate.reset()
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            log.error("Hotkey registration failed: \(message, privacy: .public)")
            statusItem.hotkeyProblem = "\(settingsStore.settings.hotkey.displayString): \(message)"
            settingsModel.hotkeyError = message
        }
    }

    // MARK: Windows

    private func showSettings() {
        settingsModel.refreshStorage()
        settingsModel.probePermission()
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: settingsModel)))
            window.title = L(ko: "CokacRecorder 설정", en: "CokacRecorder Settings", ja: "CokacRecorder 設定", zh: "CokacRecorder 设置")
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
            observeClose(of: window)
        }
        showInAppSwitcher()
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    /// A window that takes the focus: a recording ended without the user asking, and
    /// the notification alone is easy to miss.
    private func showLowDiskSpace(_ stop: LowDiskSpaceStop) {
        lowDiskWindow?.close()
        let view = LowDiskSpaceView(
            stop: stop,
            openSettings: { [weak self] in
                guard let self else { return }
                self.settingsModel.selectedTab = .storage
                self.lowDiskWindow?.close()
                self.showSettings()
            },
            close: { [weak self] in self?.lowDiskWindow?.close() }
        )
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = L(ko: "녹화 중단됨", en: "Recording Stopped", ja: "録画停止", zh: "录制已停止")
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.center()
        lowDiskWindow = window
        observeClose(of: window)
        showInAppSwitcher()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        NSSound(named: "Basso")?.play()
    }

    private func showOnboarding() {
        settingsModel.probePermission()
        if onboardingWindow == nil {
            let view = OnboardingView(
                model: settingsModel,
                relaunch: { [weak self] in self?.relaunch() },
                finish: { [weak self] in self?.finishOnboarding() }
            )
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = L(ko: "CokacRecorder 시작하기", en: "Welcome to CokacRecorder", ja: "CokacRecorderへようこそ", zh: "欢迎使用 CokacRecorder")
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            onboardingWindow = window
            observeClose(of: window)
        }
        showInAppSwitcher()
        NSApp.activate()
        onboardingWindow?.makeKeyAndOrderFront(nil)
    }

    // A menu bar app (.accessory) is left out of ⌘Tab and the Dock. While the settings,
    // onboarding or low-disk window is open the app is a regular one, so the user can switch away and
    // back with ⌘Tab; when the last of them closes it goes back to the menu bar only.

    private func showInAppSwitcher() {
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
    }

    private func observeClose(of window: NSWindow) {
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] note in
            let closing = note.object as? NSWindow
            MainActor.assumeIsolated {
                guard let self else { return }
                let stillOpen = [self.settingsWindow, self.onboardingWindow, self.lowDiskWindow].contains { window in
                    guard let window, window !== closing else { return false }
                    return window.isVisible
                }
                if !stillOpen { NSApp.setActivationPolicy(.accessory) }
            }
        }
    }

    private func finishOnboarding() {
        settingsStore.update { $0.hasCompletedOnboarding = true }
        if settingsStore.settings.showsNotification {
            feedback.requestNotificationPermission()
        }
        onboardingWindow?.close()
    }

    /// Screen Recording permission often takes effect only after a relaunch.
    /// Opens a new instance; that instance asks this one to quit and starts when it has.
    private func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            if let error {
                log.error("Relaunch failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func otherInstances() -> [NSRunningApplication] {
        guard let id = Bundle.main.bundleIdentifier else { return [] }
        return NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated }
    }


    /// Opening the app again (Finder, Spotlight, `open`) while it runs shows the settings:
    /// the way in when the menu bar item is hidden (full menu bar, or turned off in
    /// System Settings › Menu Bar).
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if coordinator != nil { showSettings() }
        return false
    }

    // MARK: Termination

    /// PRD 8: quitting while recording saves first, or the user cancels.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let coordinator, !coordinator.phase.acceptsStart else { return .terminateNow }
        if coordinator.phase.isRecording {
            let alert = NSAlert()
            alert.messageText = L(ko: "녹화 중입니다", en: "Recording in progress", ja: "録画中です", zh: "正在录制")
            alert.informativeText = L(ko: "녹화를 종료하고 파일을 저장한 뒤 CokacRecorder를 종료할까요?", en: "Stop recording, save the file and quit CokacRecorder?", ja: "録画を終了してファイルを保存し、CokacRecorderを終了しますか？", zh: "要停止录制、保存文件并退出 CokacRecorder 吗？")
            alert.addButton(withTitle: L(ko: "저장 후 종료", en: "Save and Quit", ja: "保存して終了", zh: "保存并退出"))
            alert.addButton(withTitle: L(ko: "취소", en: "Cancel", ja: "キャンセル", zh: "取消"))
            NSApp.activate()
            guard alert.runModal() == .alertFirstButtonReturn else {
                DistributedNotificationCenter.default().postNotificationName(
                    Self.terminationCancelled, object: nil, userInfo: nil, deliverImmediately: true)
                return .terminateCancel
            }
        }
        Task { @MainActor in
            await coordinator.finishForTermination()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotkeys.unregister()
        systemEvents?.stop()
    }
}
