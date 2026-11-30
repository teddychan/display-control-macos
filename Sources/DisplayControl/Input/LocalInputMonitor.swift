// THE PRIVACY PROMISE. The app tells the user: "It only checks that input happened. It never
// reads or keeps what you type." This file is the only place the app talks to IOKit HID, so a
// reviewer can check that promise by reading this one file.
//
// What this file does:
// - Matches devices by their device-level usage page and usage: Generic Desktop keyboard and
//   keypad, Generic Desktop mouse and pointer, Digitizer touchpad. Only physical devices go
//   through IOHIDManager; software-posted events (CGEvent posts, automation) and Screen
//   Sharing input never reach it. Devices flagged as virtual HID devices are skipped.
// - Opens them without seizing, so input is observed, never consumed or delayed. The waking
//   key reaches the frontmost app as usual.
// - Tracks connected physical devices and reports only whether any remain.
// - On each input value, ignores the value entirely, notes the time in `lastActivity`, and
//   emits one `LocalInputEvent`: the device class (keyboard or pointer) and the time. Nothing
//   else leaves this file.
//
// What this file, and the rest of the app, must never call or use (a unit test scans the
// sources for these):
// - IOHIDValueGetIntegerValue, IOHIDValueGetScaledValue, IOHIDValueGetBytePtr,
//   IOHIDValueGetLength, IOHIDValueGetElement
// - IOHIDElementGetUsage or IOHIDElementGetUsagePage on an event's element
// - kIOHIDOptionsTypeSeizeDevice
// - CGEventTap (CGEvent.tapCreate), NSEvent addGlobalMonitorForEvents or
//   addLocalMonitorForEvents, any Accessibility API
// - HIDIdleTime or CGEventSource idle counters: synthetic events reset them
//
// No key usages, usage pages, key codes, element values or characters are read, logged,
// stored or sent anywhere.

import Foundation
import IOKit.hid

/// The real input monitor: one non-seizing IOHIDManager per device class, scheduled on the
/// main run loop in common modes so input still counts while a menu is open.
@MainActor
final class LocalInputMonitor: LocalInputMonitoring {
    private var managers: [IOHIDManager] = []
    private var sinks: [Sink] = []
    private var coalescer = InputCoalescer(interval: 1)
    private var onInput: ((LocalInputEvent) -> Void)?
    private var onDeviceAvailabilityChange: (() -> Void)?
    private(set) var lastActivity: TimeInterval?
    var hasConnectedDevice: Bool { sinks.contains { !$0.devices.isEmpty } }

    func start(
        onInput: @escaping (LocalInputEvent) -> Void,
        onDeviceAvailabilityChange: @escaping () -> Void
    ) -> Bool {
        stop()
        self.onInput = onInput
        self.onDeviceAvailabilityChange = onDeviceAvailabilityChange
        var opened = true
        coalescer = InputCoalescer(interval: 1)
        for deviceClass in InputDeviceClass.allCases {
            let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
            IOHIDManagerSetDeviceMatchingMultiple(manager, Self.matching(deviceClass) as CFArray)
            let sink = Sink(deviceClass: deviceClass, monitor: self)
            sinks.append(sink)
            let context = Unmanaged.passUnretained(sink).toOpaque()
            // Each matched device gets its own input callback, unless it is a virtual one.
            IOHIDManagerRegisterDeviceMatchingCallback(manager, Self.deviceMatchedCallback, context)
            IOHIDManagerRegisterDeviceRemovalCallback(manager, Self.deviceRemovedCallback, context)
            IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            // Fails for keyboards without Input Monitoring.
            if IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone)) != kIOReturnSuccess {
                opened = false
            }
            managers.append(manager)
        }
        return opened
    }

    func stop() {
        onDeviceAvailabilityChange = nil
        for manager in managers {
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        managers = []
        sinks = []
        onInput = nil
    }

    func ignoreInput(until date: Date) {
        coalescer.hold(until: date, from: Date())
    }

    fileprivate func inputHappened(_ deviceClass: InputDeviceClass) {
        lastActivity = ProcessInfo.processInfo.systemUptime
        let now = Date()
        guard coalescer.admit(deviceClass, at: now) else { return }
        onInput?(LocalInputEvent(deviceClass: deviceClass, timestamp: now))
    }

    /// Device-level matching only.
    private static func matching(_ deviceClass: InputDeviceClass) -> [[String: Int]] {
        let pairs: [(page: Int, usage: Int)] = switch deviceClass {
        case .keyboard:
            [(kHIDPage_GenericDesktop, kHIDUsage_GD_Keyboard), (kHIDPage_GenericDesktop, kHIDUsage_GD_Keypad)]
        case .pointer:
            [
                (kHIDPage_GenericDesktop, kHIDUsage_GD_Mouse),
                (kHIDPage_GenericDesktop, kHIDUsage_GD_Pointer),
                (kHIDPage_Digitizer, kHIDUsage_Dig_TouchPad),
            ]
        }
        return pairs.map { [kIOHIDDeviceUsagePageKey: $0.page, kIOHIDDeviceUsageKey: $0.usage] }
    }

    /// The callback's context: which device class its manager watches.
    @MainActor
    private final class Sink {
        let deviceClass: InputDeviceClass
        weak var monitor: LocalInputMonitor?
        var devices: Set<ObjectIdentifier> = []

        init(deviceClass: InputDeviceClass, monitor: LocalInputMonitor) {
            self.deviceClass = deviceClass
            self.monitor = monitor
        }

        func fire() {
            monitor?.inputHappened(deviceClass)
        }

        func updateDevice(_ device: ObjectIdentifier, connected: Bool) {
            guard let monitor else { return }
            let hadDevice = monitor.hasConnectedDevice
            if connected {
                devices.insert(device)
            } else {
                devices.remove(device)
            }
            if hadDevice != monitor.hasConnectedDevice { monitor.onDeviceAvailabilityChange?() }
        }
    }

    /// A device matched by usage. A virtual HID device is software (automation, a remote
    /// control tool), not a physical one at the Mac, so it gets no input callback. The flag is
    /// a device-level property, `kIOHIDVirtualHIDevice` in IOHIDParameter.h.
    private static let deviceMatchedCallback: IOHIDDeviceCallback = { context, _, _, device in
        guard let context else { return }
        if (IOHIDDeviceGetProperty(device, "HIDVirtualDevice" as CFString) as? Bool) == true { return }
        IOHIDDeviceRegisterInputValueCallback(device, inputValueCallback, context)
        let sink = Unmanaged<Sink>.fromOpaque(context).takeUnretainedValue()
        let id = ObjectIdentifier(device)
        MainActor.assumeIsolated { sink.updateDevice(id, connected: true) }
    }

    private static let deviceRemovedCallback: IOHIDDeviceCallback = { context, _, _, device in
        guard let context else { return }
        let sink = Unmanaged<Sink>.fromOpaque(context).takeUnretainedValue()
        let id = ObjectIdentifier(device)
        MainActor.assumeIsolated { sink.updateDevice(id, connected: false) }
    }

    /// The input value callback, on the main run loop. It never looks at `value`.
    private static let inputValueCallback: IOHIDValueCallback = { context, _, _, _ in
        guard let context else { return }
        let sink = Unmanaged<Sink>.fromOpaque(context).takeUnretainedValue()
        MainActor.assumeIsolated { sink.fire() }
    }
}

/// Input Monitoring through IOKit HID's own access check. No Accessibility.
@MainActor
final class SystemInputMonitoringAccess: InputMonitoringAccess {
    var isGranted: Bool {
        IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    }

    func request() {
        _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
    }
}
