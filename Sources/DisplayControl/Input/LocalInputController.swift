/// Lights the display on Local input, and keeps it from going Dark without Input Monitoring.
///
/// Without Input Monitoring nothing could notice the user coming back, so Dark Now is refused,
/// and losing the permission while Dark goes Light at once.
@MainActor
final class LocalInputController {
    private let display: DisplayController
    private let monitor: LocalInputMonitoring
    private let access: InputMonitoringAccess
    private(set) var hasInputMonitoring = false

    /// Called when `hasInputMonitoring` changes.
    var onChange: (() -> Void)?
    /// Called for every event the monitor emits, before acting on it.
    var onInput: ((LocalInputEvent) -> Void)?

    init(display: DisplayController, monitor: LocalInputMonitoring, access: InputMonitoringAccess) {
        self.display = display
        self.monitor = monitor
        self.access = access
    }

    /// Reads the permission again. The user grants or revokes it in System Settings, so the
    /// app calls this at launch, when it becomes active, when the menu opens, and while Dark.
    func refreshPermission() {
        let granted = access.isGranted
        if granted != hasInputMonitoring {
            hasInputMonitoring = granted
            // A monitor opened before the grant can't see keyboards; open it again.
            monitor.stop()
            if granted {
                monitor.start { [weak self] in self?.inputHappened($0) }
            }
            onChange?()
        }
        if !granted { display.lightNow() }
    }

    func darkNow() {
        refreshPermission()
        guard hasInputMonitoring else { return }
        display.darkNow()
    }

    private func inputHappened(_ event: LocalInputEvent) {
        onInput?(event)
        if display.isDark { display.lightNow() }
    }
}
