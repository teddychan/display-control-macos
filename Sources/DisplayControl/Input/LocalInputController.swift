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
    /// The monitor opened. Granted Input Monitoring with a monitor that failed to open still
    /// can't light the display, so Dark Now needs this too.
    private(set) var isWatching = false

    /// When the latest Local input arrived, on the monotonic uptime clock, including input
    /// coalesced away before `onInput`.
    var lastActivity: TimeInterval? { monitor.lastActivity }

    /// Called when `hasInputMonitoring` or `isWatching` changes.
    var onChange: (() -> Void)?
    /// Called for every event the monitor emits, before acting on it.
    var onInput: ((LocalInputEvent) -> Void)?
    /// Lights the Dark display on Local input: the one restore attempt each input makes.
    /// `AutoDimController` replaces it so it knows the Light followed Local input.
    var wake: () -> Void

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
        self.wake = { display.lightNow() }
    }

    /// Reads the permission again and starts the monitor if it isn't watching yet. The user
    /// grants or revokes the permission in System Settings, so the app calls this at launch,
    /// when it becomes active, when the menu opens, and while Dark.
    func refreshPermission() {
        let granted = access.isGranted
        let wasWatching = isWatching
        if granted && !isWatching {
            // A monitor that failed to open (before the grant, say) is opened again.
            isWatching = monitor.start(
                onInput: { [weak self] in self?.inputHappened($0) },
                onDeviceAvailabilityChange: { [weak self] in
                    guard let self, !monitor.hasConnectedDevice, display.isDark else { return }
                    display.lightNow()
                }
            )
            if !isWatching { monitor.stop() }
        } else if !granted && isWatching {
            monitor.stop()
            isWatching = false
        }
        let changed = granted != hasInputMonitoring || isWatching != wasWatching
        // Before the Light, so its display change already reads the revoke.
        hasInputMonitoring = granted
        if !granted { display.lightNow() }
        if changed { onChange?() }
    }

    func darkNow() {
        refreshPermission()
        guard isWatching else { return }
        display.darkNow()
        if display.isDark { monitor.ignoreInput(until: now().addingTimeInterval(Self.gracePeriod)) }
    }

    private func inputHappened(_ event: LocalInputEvent) {
        onInput?(event)
        if display.isDark { wake() }
    }
}
