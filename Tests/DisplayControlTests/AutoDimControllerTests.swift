import Foundation
import Testing
import DragonKit
@testable import DisplayControl

/// A monotonic clock the test moves by hand.
@MainActor
final class FakeClock {
    var now: TimeInterval = 1_000
}

/// A timer that fires when the test advances the fake clock past its deadline.
@MainActor
final class FakeAutoDimTimer: AutoDimTimer {
    private let clock: FakeClock
    private var pending: (deadline: TimeInterval, fire: @MainActor () -> Void)?

    init(clock: FakeClock) { self.clock = clock }

    var deadline: TimeInterval? { pending?.deadline }

    func schedule(after seconds: TimeInterval, _ fire: @escaping @MainActor () -> Void) {
        pending = (clock.now + seconds, fire)
    }

    func cancel() { pending = nil }

    /// Moves the clock forward one second at a time, firing the timer when its deadline comes.
    func advance(by seconds: TimeInterval) {
        let end = clock.now + seconds
        while clock.now < end {
            clock.now = min(end, clock.now + 1)
            if let pending, clock.now >= pending.deadline {
                self.pending = nil
                pending.fire()
            }
        }
    }
}

@MainActor
struct AutoDimControllerTests {
    @MainActor struct Rig {
        let autoDim: AutoDimController
        let display: DisplayController
        let input: LocalInputController
        let monitor: FakeInputMonitor
        let access: FakeInputMonitoringAccess
        let hardware: FakeDisplayHardware
        let settings: SettingsModel
        let clock: FakeClock
        let timer: FakeAutoDimTimer
        let suite: TestSuite

        func advance(minutes: Double) { timer.advance(by: minutes * 60) }
        func advance(seconds: Double) { timer.advance(by: seconds) }
    }

    private func make(
        granted: Bool = true, hardware: FakeDisplayHardware? = nil, lock: FakeDisplayLock = FakeDisplayLock(),
        store: MemoryDarkStateStore = MemoryDarkStateStore(), configure: (SettingsModel) -> Void = { _ in }
    ) -> Rig {
        let suite = TestSuite()
        let settings = SettingsModel(suiteName: suite.name, setLoginItem: { _ in })
        configure(settings)
        let hardware = hardware ?? FakeDisplayHardware([(Fixtures.studio, Fixtures.studioState)])
        let display = DisplayController(hardware: hardware, store: store, lock: lock)
        let monitor = FakeInputMonitor()
        let access = FakeInputMonitoringAccess(granted: granted)
        let input = LocalInputController(display: display, monitor: monitor, access: access)
        let clock = FakeClock()
        let timer = FakeAutoDimTimer(clock: clock)
        let autoDim = AutoDimController(
            display: display, input: input, settings: settings, timer: timer, now: { clock.now }
        )
        input.refreshPermission()
        return Rig(
            autoDim: autoDim, display: display, input: input, monitor: monitor, access: access,
            hardware: hardware, settings: settings, clock: clock, timer: timer, suite: suite
        )
    }

    // MARK: An unreadable saved state (#48)

    @Test func anUnreadableSavedStatePausesAutoDimUntilItIsRead() {
        let store = MemoryDarkStateStore()
        store.failLoads = true
        let rig = make(store: store)
        defer { rig.suite.remove() }

        #expect(rig.autoDim.status.savedStateUnreadable)
        // Still a way to turn auto-dim off before a read lets it dim.
        #expect(rig.autoDim.status.autoDimEnabled)
        #expect(!rig.autoDim.status.darkNowEnabled)

        store.failLoads = false
        rig.display.lightNow()

        #expect(!rig.autoDim.status.savedStateUnreadable)
        #expect(rig.autoDim.status.autoDimEnabled)
        #expect(rig.autoDim.status.darkNowEnabled)
    }

    // MARK: Two running copies (#32)

    @Test func twoCopiesReachingDimAfterTogetherDarkenTheDisplayOnce() {
        let hardware = FakeDisplayHardware([(Fixtures.studio, Fixtures.studioState)])
        let locks = FakeDisplayLocks()
        let release = make(hardware: hardware, lock: FakeDisplayLock(locks)) { $0.dimAfterMinutes = 1 }
        let debug = make(hardware: hardware, lock: FakeDisplayLock(locks)) { $0.dimAfterMinutes = 1 }
        defer { release.suite.remove(); debug.suite.remove() }

        release.advance(minutes: 1)
        debug.advance(minutes: 1)

        #expect(release.autoDim.status.isDark)
        #expect(!debug.autoDim.status.isDark)
        debug.autoDim.refreshHeldElsewhere()
        #expect(debug.autoDim.status.heldElsewhere)
        #expect(!debug.autoDim.status.darkNowEnabled)

        release.monitor.send(.keyboard)
        #expect(hardware.states[Fixtures.studio.key] == Fixtures.studioState)
        debug.autoDim.refreshHeldElsewhere()
        #expect(!debug.autoDim.status.heldElsewhere)
        #expect(debug.autoDim.status.darkNowEnabled)
    }

    @Test func aSavedStateRetryNeverLetsAutoDimGoDarkInsideTheRestore() {
        // #47: this copy's own saved state can't be read at launch, and Idle passes Dim after
        // before a retry finds the file gone.
        let store = MemoryDarkStateStore()
        store.failLoads = true
        let rig = make(store: store) { $0.dimAfterMinutes = 1 }
        defer { rig.suite.remove() }
        var retries: [@MainActor () -> Void] = []
        rig.display.scheduleRetry = { retries.append($0) }
        rig.display.lightNow()          // launch
        rig.advance(minutes: 2)
        #expect(!rig.display.isDark)
        store.failLoads = false

        retries.removeFirst()()

        // Dark once, after the retry, and not put back by it: no blink.
        let brightnessWrites = rig.hardware.calls.filter { if case .setBrightness = $0 { true } else { false } }
        #expect(brightnessWrites == [.setBrightness(Fixtures.studio.key, 0)])
        #expect(rig.display.isDark)
        #expect(rig.autoDim.status.isDark)
        #expect(store.saved?.state == Fixtures.studioState)
    }

    @Test func aSavedStateRetryThatRestoresStaysLightUntilLocalInput() {
        // A crash left the display Dark; its state can't be read at launch, and Idle passes Dim
        // after before a retry reads and restores it.
        let saved = SavedDarkState(display: Fixtures.studio.key, name: "Studio Display", state: Fixtures.studioState)
        var darkState = Fixtures.studioState
        darkState.autoBrightness = false
        darkState.brightness = 0
        let hardware = FakeDisplayHardware([(Fixtures.studio, darkState)])
        let store = MemoryDarkStateStore(saved)
        store.failLoads = true
        let rig = make(hardware: hardware, store: store) { $0.dimAfterMinutes = 1 }
        defer { rig.suite.remove() }
        var retries: [@MainActor () -> Void] = []
        rig.display.scheduleRetry = { retries.append($0) }
        rig.display.lightNow()          // launch
        rig.advance(minutes: 2)
        store.failLoads = false

        retries.removeFirst()()

        #expect(hardware.states[Fixtures.studio.key] == Fixtures.studioState)
        #expect(!rig.display.isDark)
        rig.advance(minutes: 2)
        #expect(!rig.display.isDark)
    }

    @Test func aDarkNowThatFindsTheDisplayHeldSaysSoWithoutReopeningTheMenu() {
        let hardware = FakeDisplayHardware([(Fixtures.studio, Fixtures.studioState)])
        let locks = FakeDisplayLocks()
        let release = make(hardware: hardware, lock: FakeDisplayLock(locks))
        let debug = make(hardware: hardware, lock: FakeDisplayLock(locks))
        defer { release.suite.remove(); debug.suite.remove() }
        debug.autoDim.refreshHeldElsewhere()
        #expect(debug.autoDim.status.darkNowEnabled)

        release.autoDim.darkNow()
        debug.autoDim.darkNow()

        #expect(!debug.autoDim.status.isDark)
        #expect(debug.autoDim.status.heldElsewhere)
        #expect(!debug.autoDim.status.darkNowEnabled)
    }

    // MARK: Defaults

    @Test func autoDimIsOnAndDimAfterIsFiveMinutesByDefault() {
        let rig = make()
        defer { rig.suite.remove() }

        #expect(rig.autoDim.autoDim)
        #expect(rig.autoDim.dimAfterMinutes == 5)
        #expect(DimAfter.choices == [1, 2, 5, 10, 15, 30, 60])
    }

    @Test func aStoredDimAfterThatIsNotAChoiceReadsAsFive() {
        let rig = make { $0.dimAfterMinutes = 7 }
        defer { rig.suite.remove() }

        #expect(rig.autoDim.dimAfterMinutes == 5)
    }

    // MARK: Light to Dark

    @Test(arguments: [1, 2, 5, 10, 15, 30, 60])
    func goesDarkExactlyWhenIdleReachesDimAfter(minutes: Int) {
        let rig = make { $0.dimAfterMinutes = minutes }
        defer { rig.suite.remove() }

        rig.advance(seconds: Double(minutes * 60 - 1))
        #expect(!rig.display.isDark, "not one second early")

        rig.advance(seconds: 1)
        #expect(rig.display.isDark)
        #expect(rig.autoDim.status.isDark)
    }

    @Test func localInputBeforeTheDeadlinePostponesDark() {
        let rig = make()
        defer { rig.suite.remove() }

        rig.advance(minutes: 4)
        rig.monitor.send(.pointer)
        rig.advance(minutes: 4)
        #expect(!rig.display.isDark)

        rig.advance(minutes: 1)
        #expect(rig.display.isDark)
    }

    @Test func inputCoalescedAwayStillPostponesDark() {
        let rig = make()
        defer { rig.suite.remove() }
        rig.advance(minutes: 1)
        // A pointer movement the monitor dropped as a repeat of an earlier one.
        rig.monitor.lastActivity = rig.clock.now

        rig.advance(seconds: 4 * 60)
        #expect(!rig.display.isDark)
        rig.advance(seconds: 59)
        #expect(!rig.display.isDark)
        rig.advance(seconds: 1)
        #expect(rig.display.isDark)
    }

    // MARK: Dark to Light

    @Test(arguments: [InputDeviceClass.keyboard, .pointer])
    func localInputWhileDarkGoesLightAndStartsIdleOver(_ deviceClass: InputDeviceClass) {
        let rig = make()
        defer { rig.suite.remove() }
        rig.advance(minutes: 5)
        #expect(rig.display.isDark)
        rig.advance(minutes: 2)

        rig.monitor.send(deviceClass)

        #expect(!rig.display.isDark)
        #expect(rig.hardware.states[Fixtures.studio.key] == Fixtures.studioState)
        rig.advance(seconds: 5 * 60 - 1)
        #expect(!rig.display.isDark)
        rig.advance(seconds: 1)
        #expect(rig.display.isDark)
    }

    @Test func nothingButLocalInputLightsADarkDisplay() {
        let rig = make()
        defer { rig.suite.remove() }
        rig.advance(minutes: 5)

        rig.advance(minutes: 120)

        #expect(rig.display.isDark)
    }

    // MARK: Auto-dim off

    @Test func withAutoDimOffItNeverGoesDarkOnItsOwn() {
        let rig = make()
        defer { rig.suite.remove() }

        rig.autoDim.autoDim = false
        rig.advance(minutes: 24 * 60)

        #expect(!rig.display.isDark)
        #expect(rig.timer.deadline == nil)
    }

    @Test func withAutoDimOffDarkNowAndLightNowStillWork() {
        let rig = make()
        defer { rig.suite.remove() }
        rig.autoDim.autoDim = false

        rig.autoDim.darkNow()
        #expect(rig.display.isDark)
        #expect(rig.autoDim.status.lightNowEnabled)

        rig.autoDim.lightNow()
        #expect(!rig.display.isDark)
        #expect(rig.autoDim.status.darkNowEnabled)
    }

    @Test func turningAutoDimOnCountsFromTheLastLocalInput() {
        let rig = make()
        defer { rig.suite.remove() }
        rig.autoDim.autoDim = false
        rig.advance(minutes: 1)
        rig.monitor.send(.keyboard)
        rig.advance(minutes: 3)

        rig.autoDim.autoDim = true

        rig.advance(seconds: 2 * 60 - 1)
        #expect(!rig.display.isDark)
        rig.advance(seconds: 1)
        #expect(rig.display.isDark)
    }

    @Test func turningAutoDimOnAfterIdleAlreadyPassedGoesDarkAtOnce() {
        let rig = make()
        defer { rig.suite.remove() }
        rig.autoDim.autoDim = false
        rig.advance(minutes: 10)

        rig.autoDim.autoDim = true

        #expect(rig.display.isDark)
    }

    @Test func autoDimPersists() {
        let rig = make()
        defer { rig.suite.remove() }

        rig.autoDim.autoDim = false
        rig.autoDim.dimAfterMinutes = 30
        let relaunched = SettingsModel(suiteName: rig.suite.name, setLoginItem: { _ in })

        #expect(!relaunched.autoDim)
        #expect(relaunched.dimAfterMinutes == 30)
    }

    // MARK: Dim after changed

    @Test func changingDimAfterMidCountdownCountsFromTheLastLocalInput() {
        let rig = make()
        defer { rig.suite.remove() }
        rig.advance(minutes: 3)

        rig.autoDim.dimAfterMinutes = 10

        rig.advance(seconds: 7 * 60 - 1)
        #expect(!rig.display.isDark)
        rig.advance(seconds: 1)
        #expect(rig.display.isDark)
    }

    @Test func shorteningDimAfterBelowIdleGoesDarkAtOnce() {
        let rig = make()
        defer { rig.suite.remove() }
        rig.advance(minutes: 3)

        rig.autoDim.dimAfterMinutes = 2

        #expect(rig.display.isDark)
    }

    // MARK: Input Monitoring

    @Test func permissionMissingAtLaunchPausesAutoDim() {
        let rig = make(granted: false)
        defer { rig.suite.remove() }

        rig.advance(minutes: 60)

        #expect(!rig.display.isDark)
        #expect(rig.autoDim.status.needsInputMonitoring)
        #expect(!rig.autoDim.status.autoDimEnabled)
        #expect(!rig.autoDim.status.darkNowEnabled)
        #expect(!rig.autoDim.status.lightNowEnabled)
    }

    @Test func grantingPermissionResumesAutoDimCountingFromTheGrant() {
        let rig = make(granted: false)
        defer { rig.suite.remove() }
        rig.advance(minutes: 60)

        rig.access.isGranted = true
        rig.input.refreshPermission()

        #expect(!rig.display.isDark, "the grant itself is the user at the Mac")
        #expect(rig.autoDim.status.autoDimEnabled)
        rig.advance(seconds: 5 * 60 - 1)
        #expect(!rig.display.isDark)
        rig.advance(seconds: 1)
        #expect(rig.display.isDark)
    }

    @Test func permissionRevokedWhileDarkGoesLightAndPauses() {
        let rig = make()
        defer { rig.suite.remove() }
        rig.advance(minutes: 5)
        #expect(rig.display.isDark)

        rig.access.isGranted = false
        rig.input.refreshPermission()

        #expect(!rig.display.isDark)
        #expect(rig.autoDim.status.needsInputMonitoring)
        rig.advance(minutes: 60)
        #expect(!rig.display.isDark)
    }

    @Test func lightNowRetriesAFailedRestoreAfterPermissionIsRevoked() throws {
        let rig = make()
        defer { rig.suite.remove() }
        rig.autoDim.darkNow()
        try #require(rig.display.isDark)

        rig.hardware.failingWrite = "brightness"
        rig.access.isGranted = false
        rig.input.refreshPermission()
        try #require(rig.autoDim.status.isDark)
        try #require(rig.autoDim.status.needsInputMonitoring)

        let items = StatusMenu.appItems(
            .init(appName: "Display Control", status: rig.autoDim.status),
            onAllowInputMonitoring: {}, onAutoDim: { _ in }, onDarkNow: {},
            onLightNow: rig.autoDim.lightNow, onDimAfter: { _ in }
        )
        let lightNow = try #require(items.first { $0.title == L("app.menu.lightNow") })
        try #require(lightNow.isEnabled)
        rig.hardware.failingWrite = nil
        _ = lightNow.target?.perform(lightNow.action, with: lightNow)

        #expect(!rig.autoDim.status.isDark)
        #expect(!rig.autoDim.status.lightNowEnabled)
        #expect(rig.hardware.states[Fixtures.studio.key] == Fixtures.studioState)
    }

    @Test func aMonitorThatCannotOpenPausesAutoDim() {
        let suite = TestSuite()
        defer { suite.remove() }
        let settings = SettingsModel(suiteName: suite.name, setLoginItem: { _ in })
        let display = DisplayController(
            hardware: FakeDisplayHardware([(Fixtures.studio, Fixtures.studioState)]), store: MemoryDarkStateStore(),
            lock: FakeDisplayLock()
        )
        let monitor = FakeInputMonitor()
        monitor.opens = false
        let input = LocalInputController(display: display, monitor: monitor, access: FakeInputMonitoringAccess(granted: true))
        let clock = FakeClock()
        let timer = FakeAutoDimTimer(clock: clock)
        let autoDim = AutoDimController(display: display, input: input, settings: settings, timer: timer, now: { clock.now })
        input.refreshPermission()

        timer.advance(by: 60 * 60)

        #expect(!display.isDark)
        #expect(!autoDim.status.darkNowEnabled)
        #expect(!autoDim.status.isWatching)
        #expect(!autoDim.status.needsInputMonitoring)
    }

    // MARK: Quit

    @Test func quitWhileDarkGoesLight() {
        let rig = make()
        defer { rig.suite.remove() }
        rig.advance(minutes: 5)
        #expect(rig.display.isDark)

        rig.autoDim.quit()

        #expect(!rig.display.isDark)
        #expect(rig.hardware.states[Fixtures.studio.key] == Fixtures.studioState)
        #expect(rig.timer.deadline == nil)
    }

    @Test func quitAfterDarkNowPastTheDeadlineStaysLight() {
        let rig = make()
        defer { rig.suite.remove() }
        rig.autoDim.darkNow()
        rig.advance(minutes: 10)

        rig.autoDim.quit()

        #expect(!rig.display.isDark)
        #expect(rig.hardware.states[Fixtures.studio.key] == Fixtures.studioState)
    }

    @Test func lightNowPastTheDeadlineStaysLightUntilTheNextLocalInput() {
        let rig = make()
        defer { rig.suite.remove() }
        rig.autoDim.darkNow()
        rig.advance(minutes: 10)

        rig.autoDim.lightNow()
        rig.advance(minutes: 60)
        #expect(!rig.display.isDark)
        #expect(rig.autoDim.status.waitsForLocalInput)

        rig.monitor.send(.keyboard)
        #expect(!rig.autoDim.status.waitsForLocalInput)
        rig.advance(seconds: 5 * 60 - 1)
        #expect(!rig.display.isDark)
        rig.advance(seconds: 1)
        #expect(rig.display.isDark)
    }

    @Test func aDarkDisplayRestoredOnReconnectStaysLightUntilTheNextLocalInput() {
        let rig = make()
        defer { rig.suite.remove() }
        // Dark Now, so Idle hasn't been reached yet when the display comes back.
        rig.autoDim.darkNow()
        #expect(rig.display.isDark)
        rig.hardware.displays = []
        rig.display.displaysChanged()
        rig.advance(minutes: 10)

        rig.hardware.displays = [Fixtures.studio]
        rig.display.displaysChanged()

        #expect(!rig.display.isDark)
        rig.advance(minutes: 60)
        #expect(!rig.display.isDark)
        rig.monitor.send(.pointer)
        rig.advance(minutes: 5)
        #expect(rig.display.isDark)
    }

    @Test func aWakeThatFailedDoesNotMakeTheReconnectRestoreLookLocal() {
        let rig = make()
        defer { rig.suite.remove() }
        rig.autoDim.darkNow()
        rig.hardware.displays = []
        rig.display.displaysChanged()

        // Local input while the Dark display is unplugged: the restore can't happen yet.
        rig.monitor.send(.keyboard)
        #expect(rig.display.isDark)
        rig.advance(minutes: 10)

        rig.hardware.displays = [Fixtures.studio]
        rig.display.displaysChanged()

        #expect(!rig.display.isDark)
        #expect(rig.autoDim.status.waitsForLocalInput)
        rig.advance(minutes: 60)
        #expect(!rig.display.isDark)
    }

    @Test func eachLocalInputMakesOneWakeAttemptAndASuccessfulOneRestartsTheCountdown() {
        let rig = make()
        defer { rig.suite.remove() }
        rig.advance(minutes: 5)
        #expect(rig.display.isDark)
        rig.hardware.failingWrite = "autoBrightness"
        rig.hardware.failOnce = true

        rig.monitor.send(.keyboard)

        #expect(rig.display.isDark, "one attempt per input: the failed wake isn't retried at once")
        rig.advance(seconds: 2)

        rig.monitor.send(.keyboard)

        #expect(!rig.display.isDark)
        #expect(!rig.autoDim.status.waitsForLocalInput)
        rig.advance(seconds: 5 * 60 - 1)
        #expect(!rig.display.isDark)
        rig.advance(seconds: 1)
        #expect(rig.display.isDark)
    }

    @Test func localInputWhileDarkIsNotMistakenForARestore() {
        let rig = make()
        defer { rig.suite.remove() }
        rig.advance(minutes: 5)

        rig.monitor.send(.keyboard)

        #expect(!rig.autoDim.status.waitsForLocalInput)
    }

    @Test func permissionRevokedUnnoticedWhileLightIsCaughtBeforeGoingDark() {
        let rig = make()
        defer { rig.suite.remove() }
        rig.access.isGranted = false

        rig.advance(minutes: 5)

        #expect(!rig.display.isDark)
        #expect(rig.hardware.calls.isEmpty)
        #expect(rig.autoDim.status.needsInputMonitoring)
    }

    // MARK: Status

    @Test func statusFollowsEveryChangeAndReportsIt() {
        let rig = make()
        defer { rig.suite.remove() }
        var changes = 0
        rig.autoDim.onChange = { changes += 1 }

        rig.autoDim.dimAfterMinutes = 1
        #expect(rig.autoDim.status == AutoDimStatus(
            isDark: false, displayName: "Studio Display", autoDim: true, dimAfterMinutes: 1,
            needsInputMonitoring: false, canGoDark: true
        ))
        rig.advance(minutes: 1)
        #expect(rig.autoDim.status.isDark)
        #expect(!rig.autoDim.status.darkNowEnabled)
        #expect(changes >= 2)
    }

    @Test func localInputReachesOnInput() {
        let rig = make()
        defer { rig.suite.remove() }
        var events: [InputDeviceClass] = []
        rig.autoDim.onInput = { events.append($0.deviceClass) }

        rig.monitor.send(.keyboard)
        rig.monitor.send(.pointer)

        #expect(events == [.keyboard, .pointer])
    }
}
