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
    /// One global shortcut per action (`ShortcutAction`): recording, opening the
    /// recordings folder, copying the last video. All changeable in Settings › Shortcut.
    private let shortcuts: [ShortcutAction: HotkeyService] = Dictionary(
        uniqueKeysWithValues: ShortcutAction.allCases.map { ($0, HotkeyService(id: $0.hotkeyID)) }
    )
    private var hotkeys: HotkeyService { shortcuts[.toggleRecording]! }
    /// The other actions whose key is down, so auto-repeat acts once per press.
    private var heldShortcuts = Set<ShortcutAction>()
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
            hotkeys: shortcuts,
            permission: permission,
            feedback: feedback
        )
        settingsModel.onHotkeyRegistered = { [weak self] in self?.statusItem.hotkeyProblem = nil }
        NSApp.mainMenu = MainMenu.make(openSettings: #selector(openSettingsFromMenu), target: self)
        observeWindows()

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
        registerShortcut(.openFolder) { [weak self] in self?.openRecordingsFolder() }
        registerShortcut(.copyLast) { [weak self] in self?.copyLastVideo() }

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

    /// Wires the shortcut for `action` (not recording's) and registers it if it is on.
    private func registerShortcut(_ action: ShortcutAction, perform: @escaping () -> Void) {
        guard let service = shortcuts[action] else { return }
        service.onPress = { [weak self] in
            guard let self, !self.heldShortcuts.contains(action) else { return }
            self.heldShortcuts.insert(action)
            perform()
        }
        service.onRelease = { [weak self] in self?.heldShortcuts.remove(action) }
        let settings = settingsStore.settings
        guard settings.isEnabled(action) else { return }
        let combo = settings.combo(for: action)
        do {
            try service.register(combo)
        } catch {
            // Another app holds the combination: the menu item still does the same, and
            // Settings › Shortcut says why the shortcut does nothing.
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            log.error("Hotkey \(combo.displayString, privacy: .public) not registered: \(message, privacy: .public)")
            settingsModel.hotkeyErrors[action] = message
        }
    }

    private func copyLastVideo() {
        log.notice("Copying the last video (hotkey)")
        statusItem.copyLastVideo()
    }

    private func openRecordingsFolder() {
        log.notice("Opening the recordings folder (hotkey)")
        coordinator.store.revealNewestInFinder()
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
            settingsModel.hotkeyErrors[.toggleRecording] = message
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
        }
        if let settingsWindow { bringForward(settingsWindow) }
    }

    /// Settings… (⌘,) in the app menu (`MainMenu`).
    @objc private func openSettingsFromMenu() { showSettings() }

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
        bringForward(window)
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
        }
        if let onboardingWindow { bringForward(onboardingWindow) }
    }

    // A menu bar app (.accessory) is left out of ⌘Tab and the Dock, and never shows its
    // menus in the menu bar. While the settings, onboarding or low-disk window is open the
    // app is a regular one, so the user can switch away and back with ⌘Tab and the menu
    // bar shows CokacRecorder's menus (`MainMenu`); when the last of them closes it goes
    // back to the menu bar item only.

    /// Puts the window in front, with the app active and owning the menu bar.
    private func bringForward(_ window: NSWindow) {
        let becameRegular = NSApp.activationPolicy() != .regular
        if becameRegular {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        coordinator?.refreshExcludedWindows()  // also for a window that doesn't become key
        guard becameRegular else { return }
        // Right after .accessory → .regular, macOS often makes the app active but leaves
        // the previous app's menus in the menu bar. Check once the switch has settled. Only
        // while CokacRecorder is still the active app with this window key: if the user has
        // moved to another app meanwhile, their focus is left alone. Then hand activation
        // to the Dock (cooperatively: the active app yields first) and take it back, which
        // makes the menu bar follow.
        Task { @MainActor [weak window] in
            try? await Task.sleep(for: .milliseconds(150))
            guard let window, window.isVisible, window.isKeyWindow, NSApp.isActive else { return }
            let owner = NSWorkspace.shared.menuBarOwningApplication
            guard owner?.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
            guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return }
            log.notice("Menu bar still owned by \(owner?.bundleIdentifier ?? "none", privacy: .public); reactivating")
            NSApp.yieldActivation(to: dock)
            dock.activate(from: NSRunningApplication.current, options: [])
            try? await Task.sleep(for: .milliseconds(150))
            guard window.isVisible else { return }
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(150))
            if window.isVisible, !NSApp.isActive {
                // Left as is rather than forced: the user may have moved on meanwhile.
                log.error("Reactivation was refused; CokacRecorder is not the active app")
            }
        }
    }

    /// Watches every window of the app, once: when the last titled one (settings,
    /// onboarding, low-disk, About, an alert) closes, back to the menu bar only; when one
    /// becomes key during a recording, it is left out of the video.
    /// The status item, its menus and the input overlay are untitled, so they don't count.
    private func observeWindows() {
        let center = NotificationCenter.default
        center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            let closing = note.object as? NSWindow
            MainActor.assumeIsolated {
                guard closing?.styleMask.contains(.titled) == true else { return }
                let stillOpen = NSApp.windows.contains { window in
                    window !== closing && window.isVisible && window.styleMask.contains(.titled)
                }
                if !stillOpen { NSApp.setActivationPolicy(.accessory) }
            }
        }
        center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.coordinator?.refreshExcludedWindows() }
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
