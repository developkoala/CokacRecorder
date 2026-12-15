import AppKit
import QuickRecordCore

/// Stops a recording on sleep, screen lock, user switch or when the recorded
/// display goes away (PRD 8). Recording never resumes by itself afterwards.
@MainActor
final class SystemEventMonitor {
    private let coordinator: RecordingCoordinator
    private var tokens: [(NotificationCenter, NSObjectProtocol)] = []

    init(coordinator: RecordingCoordinator) {
        self.coordinator = coordinator
    }

    func start() {
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.willSleepNotification) { $0.stopForSystemEvent(.systemSleep) }
        observe(workspace, NSWorkspace.screensDidSleepNotification) { $0.stopForSystemEvent(.systemSleep) }
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.stopForSystemEvent(.screenLocked) }

        let distributed = DistributedNotificationCenter.default()
        observe(distributed, Notification.Name("com.apple.screenIsLocked")) { $0.stopForSystemEvent(.screenLocked) }

        observe(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification) { coordinator in
            guard let displayID = coordinator.recordingDisplayID else { return }
            let present = NSScreen.screens.contains { DisplaySelectionService.displayID(of: $0) == displayID }
            if !present { coordinator.stopForSystemEvent(.displayDisconnected) }
        }
    }

    private func observe(
        _ center: NotificationCenter,
        _ name: Notification.Name,
        _ action: @escaping @MainActor (RecordingCoordinator) -> Void
    ) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                action(self.coordinator)
            }
        }
        tokens.append((center, token))
    }

    func stop() {
        for (center, token) in tokens { center.removeObserver(token) }
        tokens.removeAll()
    }
}
