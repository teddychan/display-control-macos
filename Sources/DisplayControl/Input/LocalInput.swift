import Foundation

/// Which kind of physical device sent Local input. The only thing the app learns about a
/// device.
enum InputDeviceClass: CaseIterable, Sendable {
    case keyboard
    case pointer
}

/// "Local input happened": the one event the input monitor emits. It carries the device
/// class and the time, and nothing else. Never add a field holding what was typed or where the
/// pointer went.
struct LocalInputEvent: Equatable, Sendable {
    let deviceClass: InputDeviceClass
    let timestamp: Date
}

/// Watches physical keyboards, trackpads and mice for Local input.
@MainActor
protocol LocalInputMonitoring: AnyObject {
    /// Delivers input and changes in physical device availability on the main thread.
    /// Returns whether every device class could be watched.
    func start(
        onInput: @escaping (LocalInputEvent) -> Void,
        onDeviceAvailabilityChange: @escaping () -> Void
    ) -> Bool
    func stop()
    var hasConnectedDevice: Bool { get }
    /// Drops input until `date` without counting it toward coalescing, so the first input
    /// after `date` always gets through.
    func ignoreInput(until date: Date)
    /// When the latest input arrived, coalesced away or not, on the monotonic uptime clock
    /// (`ProcessInfo.systemUptime`); `nil` before any. Idle counts from this, so dropping
    /// repeats never makes Idle look longer than it is.
    var lastActivity: TimeInterval? { get }
}

/// The Input Monitoring permission, the only one the app asks for.
@MainActor
protocol InputMonitoringAccess: AnyObject {
    var isGranted: Bool { get }
    /// Shows the system prompt the first time; after that it does nothing visible.
    func request()
}

/// Lets through at most one event per device class per `interval`, so a stream of pointer
/// movement doesn't flood the app.
struct InputCoalescer {
    let interval: TimeInterval
    private var last: [InputDeviceClass: Date] = [:]
    private var held: Range<Date>?

    init(interval: TimeInterval) {
        self.interval = interval
    }

    /// Drops every event from `start` until `end`, and forgets earlier events, so the first
    /// event after `end` is let through.
    mutating func hold(until end: Date, from start: Date) {
        held = start..<max(start, end)
        last = [:]
    }

    mutating func admit(_ deviceClass: InputDeviceClass, at now: Date) -> Bool {
        // Only inside the window: a wall clock set backwards must not stretch it.
        if let held, held.contains(now) { return false }
        // A wall clock set backwards gives a negative gap; let that event through rather than
        // dropping input until the clock catches up.
        if let previous = last[deviceClass] {
            let gap = now.timeIntervalSince(previous)
            if gap >= 0 && gap < interval { return false }
        }
        last[deviceClass] = now
        return true
    }
}
