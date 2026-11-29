import Foundation

/// The real `DarkWatch`: a timer every quarter second, plus ColorSync's profile notifications.
///
/// Each check is one `CGGetDisplayTransferByTable` call, and a write only happens when the table
/// is no longer black, so CPU use stays negligible. Night Shift doesn't write the transfer table
/// (checked on a Studio Display); the timer would catch it if a future macOS did.
@MainActor
final class SystemDarkWatch: DarkWatch {
    static let interval = DispatchTimeInterval.milliseconds(250)
    /// The values of `kColorSyncDisplayDeviceProfilesNotification` and
    /// `kColorSyncDeviceProfilesNotification`. The constants themselves are global `var`s, which
    /// Swift 6 won't read from here.
    static let colorSyncNotifications = [
        Notification.Name("com.apple.ColorSync.DisplayProfileNotification"),
        Notification.Name("com.apple.ColorSync.DeviceProfilesNotification"),
    ]

    private var timer: DispatchSourceTimer?
    private var observers: [NSObjectProtocol] = []

    func start(_ check: @escaping @MainActor () -> Void) {
        stop()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + Self.interval, repeating: Self.interval, leeway: .milliseconds(50))
        timer.setEventHandler { MainActor.assumeIsolated { check() } }
        timer.resume()
        self.timer = timer

        let center = DistributedNotificationCenter.default()
        observers = Self.colorSyncNotifications.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { check() }
            }
        }
    }

    func stop() {
        timer?.cancel()
        timer = nil
        observers.forEach(DistributedNotificationCenter.default().removeObserver)
        observers = []
    }
}
