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
    /// Starts watching, calling `onInput` on the main thread. Returns whether every device
    /// class could be watched; on `false` the caller stops it and tries again later.
    func start(onInput: @escaping (LocalInputEvent) -> Void) -> Bool
    func stop()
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

    init(interval: TimeInterval) {
        self.interval = interval
    }

    mutating func admit(_ deviceClass: InputDeviceClass, at now: Date) -> Bool {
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
