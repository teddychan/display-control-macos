import CoreGraphics
import Foundation
import IOKit.hid
import Testing
import DragonKit
@testable import DisplayControl

/// The time the fake clock reads during controller tests.
private let t0 = Date(timeIntervalSinceReferenceDate: 10_000)

/// A monitor the test drives by hand.
@MainActor
final class FakeInputMonitor: LocalInputMonitoring {
    private var onInput: ((LocalInputEvent) -> Void)?
    private var onDeviceAvailabilityChange: (() -> Void)?
    private(set) var hasConnectedDevice = false
    private(set) var starts = 0
    /// What `start` reports: whether every device class could be watched.
    var opens = true
    var isRunning: Bool { onInput != nil }

    func start(
        onInput: @escaping (LocalInputEvent) -> Void,
        onDeviceAvailabilityChange: @escaping () -> Void
    ) -> Bool {
        starts += 1
        self.onInput = onInput
        self.onDeviceAvailabilityChange = onDeviceAvailabilityChange
        return opens
    }

    func stop() {
        onInput = nil
        onDeviceAvailabilityChange = nil
        hasConnectedDevice = false
    }

    func setConnectedDeviceCount(_ count: Int) {
        let hasDevice = count > 0
        guard hasDevice != hasConnectedDevice else { return }
        hasConnectedDevice = hasDevice
        onDeviceAvailabilityChange?()
    }

    var lastActivity: TimeInterval?

    private(set) var ignoredUntil: Date?
    func ignoreInput(until date: Date) { ignoredUntil = date }

    /// Sends input `seconds` after `t0`.
    func send(_ deviceClass: InputDeviceClass, at seconds: TimeInterval = 5) {
        onInput?(LocalInputEvent(deviceClass: deviceClass, timestamp: t0.addingTimeInterval(seconds)))
    }
}

@MainActor
final class FakeInputMonitoringAccess: InputMonitoringAccess {
    var isGranted: Bool
    private(set) var requests = 0

    init(granted: Bool) { isGranted = granted }

    func request() { requests += 1 }
}

@MainActor
struct LocalInputControllerTests {
    private func make(
        granted: Bool = true, opens: Bool = true
    ) -> (LocalInputController, DisplayController, FakeInputMonitor, FakeInputMonitoringAccess, FakeDisplayHardware) {
        let hardware = FakeDisplayHardware([(Fixtures.studio, Fixtures.studioState)])
        let display = DisplayController(hardware: hardware, store: MemoryDarkStateStore(), lock: FakeDisplayLock())
        let monitor = FakeInputMonitor()
        monitor.opens = opens
        let access = FakeInputMonitoringAccess(granted: granted)
        let input = LocalInputController(display: display, monitor: monitor, access: access, now: { t0 })
        input.refreshPermission()
        return (input, display, monitor, access, hardware)
    }

    @Test(arguments: [InputDeviceClass.keyboard, .pointer])
    func localInputWhileDarkGoesLight(_ deviceClass: InputDeviceClass) {
        let (input, display, monitor, _, hardware) = make()
        input.darkNow()
        #expect(display.isDark)

        monitor.send(deviceClass)

        #expect(!display.isDark)
        #expect(hardware.states[Fixtures.studio.key] == Fixtures.studioState)
    }

    @Test func darkNowHasTheMonitorIgnoreTheTailOfTheClickThatChoseIt() {
        let (input, _, monitor, _, _) = make()

        input.darkNow()

        #expect(monitor.ignoredUntil == t0.addingTimeInterval(1))
    }

    @Test func aRefusedDarkNowIgnoresNothing() {
        let (input, _, monitor, _, _) = make(opens: false)

        input.darkNow()

        #expect(monitor.ignoredUntil == nil)
    }

    @Test func inputWhileLightChangesNothing() {
        let (_, display, monitor, _, hardware) = make()

        monitor.send(.keyboard)

        #expect(!display.isDark)
        #expect(hardware.calls.isEmpty)
    }

    @Test func withoutInputMonitoringDarkNowDoesNothingAndTheMonitorIsOff() {
        let (input, display, monitor, _, hardware) = make(granted: false)

        input.darkNow()

        #expect(!input.hasInputMonitoring)
        #expect(!display.isDark)
        #expect(!monitor.isRunning)
        #expect(hardware.calls.isEmpty)
    }

    @Test func aMonitorThatFailedToOpenBlocksDarkNowAndIsRetried() {
        let (input, display, monitor, _, hardware) = make(opens: false)

        input.darkNow()

        #expect(!display.isDark)
        #expect(hardware.calls.isEmpty)
        #expect(!monitor.isRunning)
        #expect(input.hasInputMonitoring && !input.isWatching)

        var changes = 0
        input.onChange = { changes += 1 }
        monitor.opens = true
        input.darkNow()

        #expect(display.isDark)
        #expect(monitor.isRunning && input.isWatching)
        #expect(changes == 1)
    }

    @Test func permissionRevokedWhileDarkGoesLightAtOnce() {
        let (input, display, monitor, access, hardware) = make()
        input.darkNow()
        var changes = 0
        input.onChange = { changes += 1 }

        access.isGranted = false
        input.refreshPermission()

        #expect(!display.isDark)
        #expect(hardware.states[Fixtures.studio.key] == Fixtures.studioState)
        #expect(!input.hasInputMonitoring)
        #expect(!monitor.isRunning)
        #expect(changes == 1)
    }

    @Test func disconnectingTheLastDeviceWhileDarkGoesLightAtOnce() {
        let (input, display, monitor, _, hardware) = make()
        var inputs: [LocalInputEvent] = []
        input.onInput = { inputs.append($0) }
        #expect(!monitor.hasConnectedDevice)

        monitor.setConnectedDeviceCount(2)
        #expect(monitor.hasConnectedDevice)
        input.darkNow()
        #expect(display.isDark)

        monitor.setConnectedDeviceCount(1)
        #expect(display.isDark)
        monitor.setConnectedDeviceCount(0)
        #expect(!monitor.hasConnectedDevice)
        #expect(!display.isDark)
        #expect(hardware.states[Fixtures.studio.key] == Fixtures.studioState)

        monitor.setConnectedDeviceCount(1)
        #expect(monitor.hasConnectedDevice)
        #expect(!display.isDark)
        #expect(input.isWatching && monitor.starts == 1)
        #expect(inputs.isEmpty)

        input.darkNow()
        #expect(display.isDark)
        monitor.send(.pointer)
        #expect(!display.isDark)
        #expect(inputs.map(\.deviceClass) == [.pointer])
    }

    @Test func darkNowStillWorksWithNoConnectedDevice() {
        let (input, display, monitor, _, _) = make()
        #expect(!monitor.hasConnectedDevice)

        input.darkNow()

        #expect(display.isDark)
    }

    /// The Light a revoke causes reports a display change; whoever reads the input then must
    /// already see the revoke, not a granted permission with a monitor that failed to open.
    @Test func theLightARevokeCausesAlreadySeesTheRevoke() {
        let (input, display, _, access, _) = make()
        input.darkNow()
        var seenWhileLighting: [(granted: Bool, watching: Bool)] = []
        display.onChange = { seenWhileLighting.append((input.hasInputMonitoring, input.isWatching)) }

        access.isGranted = false
        input.refreshPermission()

        #expect(!seenWhileLighting.isEmpty)
        #expect(seenWhileLighting.allSatisfy { !$0.granted && !$0.watching })
    }

    @Test func grantingPermissionLaterStartsTheMonitorWithoutARelaunch() {
        let (input, display, monitor, access, _) = make(granted: false)
        var changes = 0
        input.onChange = { changes += 1 }

        access.isGranted = true
        input.refreshPermission()
        input.refreshPermission()

        #expect(input.hasInputMonitoring)
        #expect(monitor.isRunning && monitor.starts == 1)
        #expect(changes == 1)
        input.darkNow()
        #expect(display.isDark)
    }

    @Test func everyEmittedEventReachesOnInput() {
        let (input, _, monitor, _, _) = make()
        var seen: [InputDeviceClass] = []
        input.onInput = { seen.append($0.deviceClass) }

        monitor.send(.keyboard)
        monitor.send(.pointer)

        #expect(seen == [.keyboard, .pointer])
    }
}


struct InputCoalescerTests {
    private let start = Date(timeIntervalSinceReferenceDate: 1_000)

    @Test func atMostOneEventPerClassPerSecond() {
        var coalescer = InputCoalescer(interval: 1)
        let admitted = [0, 0.2, 0.5, 0.99, 1.0, 1.5, 2.1].map {
            coalescer.admit(.pointer, at: start.addingTimeInterval($0))
        }
        #expect(admitted == [true, false, false, false, true, false, true])
    }

    @Test func classesAreCoalescedSeparately() {
        var coalescer = InputCoalescer(interval: 1)
        let admitted = [(InputDeviceClass.pointer, 0.0), (.keyboard, 0.1), (.pointer, 0.2), (.keyboard, 0.3)].map {
            coalescer.admit($0.0, at: start.addingTimeInterval($0.1))
        }
        #expect(admitted == [true, true, false, false])
    }

    @Test func aHoldDropsInputWithoutUsingUpTheNextSecond() {
        var coalescer = InputCoalescer(interval: 1)
        let before = coalescer.admit(.pointer, at: start)
        coalescer.hold(until: start.addingTimeInterval(1), from: start)
        // The tail of the click at 0.8 is dropped; a deliberate touch at 1.2 still gets through.
        let admitted = [0.1, 0.8, 1.2, 1.5].map { coalescer.admit(.pointer, at: start.addingTimeInterval($0)) }
        #expect(before)
        #expect(admitted == [false, false, true, false])
    }

    @Test func aClockSetBackwardsDoesNotStretchAHold() {
        var coalescer = InputCoalescer(interval: 1)
        coalescer.hold(until: start.addingTimeInterval(1), from: start)
        let admitted = coalescer.admit(.keyboard, at: start.addingTimeInterval(-3_600))
        #expect(admitted)
    }

    @Test func aClockSetBackwardsDoesNotSilenceInput() {
        var coalescer = InputCoalescer(interval: 1)
        let first = coalescer.admit(.keyboard, at: start)
        let afterClockChange = coalescer.admit(.keyboard, at: start.addingTimeInterval(-3_600))
        #expect(first && afterClockChange)
    }
}

struct LocalInputEventTests {
    @Test func carriesOnlyDeviceClassAndTimestamp() {
        let event = LocalInputEvent(deviceClass: .keyboard, timestamp: Date())
        #expect(Mirror(reflecting: event).children.map(\.label) == ["deviceClass", "timestamp"])
        #expect(InputDeviceClass.allCases == [.keyboard, .pointer])
    }
}

@MainActor
struct InputMonitoringPermissionTests {
    @Test func rowReadsLiveStatusAndRequestsThroughTheAccess() {
        let access = FakeInputMonitoringAccess(granted: false)
        let permission = InputMonitoringPermission.make(access: access)

        #expect(permission.id == "inputMonitoring")
        #expect(!permission.isGranted)
        access.isGranted = true
        #expect(permission.isGranted)
        #expect(permission.canRequest)
    }

    @Test func opensTheInputMonitoringPane() {
        #expect(!InputMonitoringPermission.settingsURLs.isEmpty)
        #expect(InputMonitoringPermission.settingsURLs.allSatisfy { $0.absoluteString.hasSuffix("?Privacy_ListenEvent") })
    }
}

/// The privacy promise, checked over the app's sources: a forbidden symbol anywhere in code
/// (comments are skipped, since the input monitor's header names them) fails the build.
struct PrivacyScanTests {
    private static let sources = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Sources")

    private static let forbidden = [
        "IOHIDValueGetIntegerValue", "IOHIDValueGetScaledValue", "IOHIDValueGetBytePtr",
        "IOHIDValueGetLength", "IOHIDValueGetElement", "IOHIDValueGetTimeStamp",
        "IOHIDElementGetUsage", "IOHIDElementGetUsagePage", "IOHIDElementGetCookie",
        "kIOHIDOptionsTypeSeizeDevice",
        "CGEventTap", "tapCreate", "addGlobalMonitorForEvents", "addLocalMonitorForEvents",
        "HIDIdleTime", "CGEventSource", "secondsSinceLastEventType",
        "AXIsProcessTrusted", "AXUIElement", "DragonPermission.accessibility", ".accessibility(",
        "IOHIDManagerSetInputValueMatching", "IOHIDDeviceGetValue",
    ]

    /// Every Swift file under Sources, with `//` comments removed.
    private static func code() throws -> [(file: String, text: String)] {
        let enumerator = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        return try enumerator.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }.map { url in
            let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false)
            let code = lines.map { line in line.range(of: "//").map { String(line[..<$0.lowerBound]) } ?? String(line) }
            return (url.lastPathComponent, code.joined(separator: "\n"))
        }
    }

    @Test func noForbiddenSymbolAppearsInTheSources() throws {
        let files = try Self.code()
        #expect(files.count > 10)
        for (file, text) in files {
            for symbol in Self.forbidden {
                #expect(!text.contains(symbol), "\(symbol) in \(file)")
            }
        }
    }

    @Test func allIOKitHIDCodeIsInOneFile() throws {
        let files = try Self.code().filter { $0.text.contains("IOHID") || $0.text.contains("IOKit") }.map(\.file)
        #expect(files == ["LocalInputMonitor.swift"])
    }

    @Test func theInputMonitorStatesThePromiseAndTheForbiddenListAtItsTop() throws {
        let url = Self.sources.appending(path: "DisplayControl/Input/LocalInputMonitor.swift")
        let header = try String(contentsOf: url, encoding: .utf8).prefix(2_500)
        #expect(header.hasPrefix("// THE PRIVACY PROMISE"))
        #expect(header.contains("It never\n// reads or keeps what you type."))
        for symbol in ["IOHIDValueGetIntegerValue", "IOHIDValueGetScaledValue", "IOHIDValueGetBytePtr",
                       "IOHIDValueGetLength", "IOHIDValueGetElement", "IOHIDElementGetUsage",
                       "CGEventTap", "addGlobalMonitorForEvents", "HIDIdleTime", "CGEventSource"] {
            #expect(header.contains(symbol), "\(symbol)")
        }
    }
}

/// Posts synthetic key and mouse events and checks the real monitor sees none of them. Needs
/// Input Monitoring and event posting granted to the test runner; skipped otherwise. The key
/// is Shift alone and the mouse "moves" to where it already is, so nothing reaches any app.
/// A person using the Mac makes real input that can't be told from a leak, so a quiet second
/// comes first; if it isn't quiet, a failure is recorded as a known issue rather than a fail.
@MainActor
struct LocalInputMonitorIntegrationTests {
    nonisolated static var canRun: Bool {
        IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted && CGPreflightPostEventAccess()
    }

    @Test(.enabled(if: canRun, "needs Input Monitoring and event posting for the test runner"))
    func syntheticEventsProduceNoCallback() async throws {
        let monitor = LocalInputMonitor()
        var events: [LocalInputEvent] = []
        #expect(monitor.start(onInput: { events.append($0) }, onDeviceAvailabilityChange: {}))
        defer { monitor.stop() }
        // Let the managers open and settle, then watch one second with nothing posted.
        try await Task.sleep(for: .milliseconds(500))
        events.removeAll()
        try await Task.sleep(for: .seconds(1))
        let someoneIsAtTheMac = !events.isEmpty
        events.removeAll()

        let shift: CGKeyCode = 0x38
        CGEvent(keyboardEventSource: nil, virtualKey: shift, keyDown: true)?.post(tap: .cghidEventTap)
        CGEvent(keyboardEventSource: nil, virtualKey: shift, keyDown: false)?.post(tap: .cghidEventTap)
        let location = CGEvent(source: nil)?.location ?? .zero
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: location, mouseButton: .left)?
            .post(tap: .cghidEventTap)
        try await Task.sleep(for: .seconds(1))

        if someoneIsAtTheMac {
            withKnownIssue("someone is using the Mac, so real input can't be told from posted input", isIntermittent: true) {
                #expect(events.isEmpty)
            }
        } else {
            #expect(events.isEmpty)
        }
    }
}
