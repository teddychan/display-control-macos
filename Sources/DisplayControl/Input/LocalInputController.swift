import Foundation

/// Lights the display on Local input, and keeps it from going Dark without Input Monitoring.
///
/// Without Input Monitoring, or with a monitor that couldn't open, nothing could notice the
/// user coming back: Dark Now is refused, and losing the permission while Dark goes Light at
/// once.
@MainActor
final class LocalInputController {
    /// Input this soon after Dark Now is the tail of the click or key press that chose it (the
    /// key or button coming up, the finger leaving the trackpad), not the user coming back.
    static let gracePeriod: TimeInterval = 1

    private let display: DisplayController
    private let monitor: LocalInputMonitoring
    private let access: InputMonitoringAccess
    private let now: () -> Date
    private(set) var hasInputMonitoring = false
    private var isWatching = false
    private var wentDarkAt: Date?

    /// Called when `hasInputMonitoring` changes.
    var onChange: (() -> Void)?
    /// Called for every event the monitor emits, before acting on it.
    var onInput: ((LocalInputEvent) -> Void)?

    init(
        display: DisplayController,
        monitor: LocalInputMonitoring,
        access: InputMonitoringAccess,
        now: @escaping () -> Date = Date.init
    ) {
        self.display = display
        self.monitor = monitor
        self.access = access
        self.now = now
    }

    /// Reads the permission again and starts the monitor if it isn't watching yet. The user
    /// grants or revokes the permission in System Settings, so the app calls this at launch,
    /// when it becomes active, when the menu opens, and while Dark.
    func refreshPermission() {
        let granted = access.isGranted
        if granted && !isWatching {
            // A monitor that failed to open (before the grant, say) is opened again.
            isWatching = monitor.start { [weak self] in self?.inputHappened($0) }
            if !isWatching { monitor.stop() }
        } else if !granted && isWatching {
            monitor.stop()
            isWatching = false
        }
        if !granted { display.lightNow() }
        if granted != hasInputMonitoring {
            hasInputMonitoring = granted
            onChange?()
        }
    }

    func darkNow() {
        refreshPermission()
        guard isWatching else { return }
        display.darkNow()
        if display.isDark { wentDarkAt = now() }
    }

    private func inputHappened(_ event: LocalInputEvent) {
        onInput?(event)
        guard display.isDark else { return }
        if let wentDarkAt {
            let sinceDark = event.timestamp.timeIntervalSince(wentDarkAt)
            if sinceDark >= 0 && sinceDark < Self.gracePeriod { return }
        }
        display.lightNow()
    }
}
