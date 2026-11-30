import AppKit
import DragonKit
import Testing
@testable import DisplayControl

/// Settings › General › Display: which display Dark Now and auto-dim act on.
@MainActor
struct DisplayChoiceTests {
    // MARK: The popup's list

    @Test func listsOnlyControllableDisplaysAndSelectsTheDefault() {
        let choices = DisplayChoices(
            connected: [Fixtures.builtIn, Fixtures.dell, Fixtures.virtual, Fixtures.studio], chosen: nil
        )

        #expect(choices.choices == [
            DisplayChoice(key: Fixtures.dell.key, name: "DELL U2723QE", isAvailable: true),
            DisplayChoice(key: Fixtures.studio.key, name: "Studio Display", isAvailable: true),
        ])
        #expect(choices.selected == Fixtures.studio.key)
    }

    @Test func aChosenDisplayIsSelected() {
        let choices = DisplayChoices(connected: [Fixtures.dell, Fixtures.studio], chosen: .init(Fixtures.dell))
        #expect(choices.selected == Fixtures.dell.key)
    }

    @Test func aMissingChosenDisplayStaysSelectedAndShowsUnavailable() {
        let choices = DisplayChoices(connected: [Fixtures.studio], chosen: .init(Fixtures.dell))

        #expect(choices.choices == [
            DisplayChoice(key: Fixtures.studio.key, name: "Studio Display", isAvailable: true),
            DisplayChoice(key: Fixtures.dell.key, name: "DELL U2723QE", isAvailable: false),
        ])
        #expect(choices.selected == Fixtures.dell.key)
    }

    @Test func displaysWithTheSameNameAreNumbered() {
        var twin = Fixtures.dell
        twin.key.serial = 8
        twin.displayID = 5

        let choices = DisplayChoices(connected: [Fixtures.dell, Fixtures.studio, twin], chosen: nil)

        #expect(choices.choices.map(\.name) == ["DELL U2723QE (1)", "Studio Display", "DELL U2723QE (2)"])
    }

    @Test func nothingControllableConnectedSelectsNothing() {
        let choices = DisplayChoices(connected: [Fixtures.builtIn, Fixtures.virtual], chosen: nil)
        #expect(choices.choices.isEmpty)
        #expect(choices.selected == nil)
    }

    // MARK: Acting on the chosen display

    @MainActor struct Rig {
        let autoDim: AutoDimController
        let display: DisplayController
        let hardware: FakeDisplayHardware
        let settings: SettingsModel
        let monitor: FakeInputMonitor
        let clock: FakeClock
        let timer: FakeAutoDimTimer
        let suite: TestSuite
    }

    private func make(configure: (SettingsModel) -> Void = { _ in }) -> Rig {
        let suite = TestSuite()
        let settings = SettingsModel(suiteName: suite.name, setLoginItem: { _ in })
        configure(settings)
        let hardware = FakeDisplayHardware([
            (Fixtures.studio, Fixtures.studioState), (Fixtures.dell, Fixtures.dellState),
        ])
        let display = DisplayController(hardware: hardware, store: MemoryDarkStateStore(), lock: FakeDisplayLock(), watch: FakeDarkWatch())
        let monitor = FakeInputMonitor()
        let input = LocalInputController(
            display: display, monitor: monitor, access: FakeInputMonitoringAccess(granted: true)
        )
        let clock = FakeClock()
        let timer = FakeAutoDimTimer(clock: clock)
        let autoDim = AutoDimController(
            display: display, input: input, settings: settings, timer: timer, now: { clock.now }
        )
        input.refreshPermission()
        return Rig(
            autoDim: autoDim, display: display, hardware: hardware, settings: settings,
            monitor: monitor, clock: clock, timer: timer, suite: suite
        )
    }

    @Test func darkNowActsOnTheChosenDisplay() {
        let rig = make()
        defer { rig.suite.remove() }

        rig.autoDim.chooseDisplay(Fixtures.dell.key)
        rig.autoDim.darkNow()

        #expect(rig.hardware.states[Fixtures.dell.key]?.brightness == 0)
        #expect(rig.hardware.states[Fixtures.studio.key] == Fixtures.studioState)
        #expect(rig.autoDim.status.displayName == "DELL U2723QE")
    }

    @Test func autoDimActsOnTheChosenDisplay() {
        let rig = make()
        defer { rig.suite.remove() }

        rig.autoDim.chooseDisplay(Fixtures.dell.key)
        rig.timer.advance(by: 5 * 60)

        #expect(rig.display.isDark)
        #expect(rig.hardware.states[Fixtures.dell.key]?.brightness == 0)
        #expect(rig.hardware.states[Fixtures.studio.key] == Fixtures.studioState)
    }

    @Test func choosingAnotherDisplayWhileDarkLightsTheOldOneFirst() {
        let rig = make()
        defer { rig.suite.remove() }
        rig.autoDim.darkNow()
        rig.hardware.clearCalls()

        rig.autoDim.chooseDisplay(Fixtures.dell.key)

        let studio = Fixtures.studio.key
        #expect(rig.hardware.calls == [
            .setAutoBrightness(studio, true),
            .setBrightness(studio, 0.421),
            .setGamma(studio, Fixtures.ramp),
        ])
        #expect(!rig.display.isDark)
        #expect(rig.hardware.states[studio] == Fixtures.studioState)
        #expect(rig.autoDim.status.displayName == "DELL U2723QE")
        rig.autoDim.darkNow()
        #expect(rig.hardware.states[Fixtures.dell.key]?.brightness == 0)
    }

    @Test func aSwitchWaitsUntilTheDarkDisplayIsRestored() {
        let rig = make()
        defer { rig.suite.remove() }
        rig.autoDim.darkNow()
        rig.hardware.failingWrite = "brightness"

        rig.autoDim.chooseDisplay(Fixtures.dell.key)

        #expect(rig.display.isDark)
        #expect(rig.settings.chosenDisplay == ChosenDisplay(Fixtures.studio))
        #expect(rig.autoDim.displayChoices.selected == Fixtures.studio.key)
    }

    @Test func theDefaultDisplayIsKeptAsTheChoiceOnceSeen() {
        let rig = make()
        defer { rig.suite.remove() }
        #expect(rig.settings.chosenDisplay == ChosenDisplay(Fixtures.studio))

        rig.hardware.displays = [Fixtures.dell]
        rig.display.displaysChanged()
        rig.autoDim.darkNow()

        #expect(!rig.display.isDark)
        #expect(rig.hardware.states[Fixtures.dell.key] == Fixtures.dellState)
        #expect(rig.autoDim.displayChoices.choices == [
            DisplayChoice(key: Fixtures.dell.key, name: "DELL U2723QE", isAvailable: true),
            DisplayChoice(key: Fixtures.studio.key, name: "Studio Display", isAvailable: false),
        ])
    }

    @Test func withNoDisplayAtLaunchTheFirstOneSeenBecomesTheChoice() {
        let rig = make()
        defer { rig.suite.remove() }
        rig.settings.chosenDisplay = nil
        rig.hardware.displays = []
        rig.display.displaysChanged()
        #expect(rig.settings.chosenDisplay == nil)

        rig.hardware.displays = [Fixtures.dell]
        rig.display.displaysChanged()

        #expect(rig.settings.chosenDisplay == ChosenDisplay(Fixtures.dell))
    }

    @Test func aMissingChosenDisplayIsNeverSwappedForAnother() {
        let rig = make()
        defer { rig.suite.remove() }
        rig.autoDim.chooseDisplay(Fixtures.dell.key)

        rig.hardware.displays = [Fixtures.studio]
        rig.display.displaysChanged()
        rig.autoDim.darkNow()
        rig.timer.advance(by: 60 * 60)

        #expect(!rig.display.isDark)
        #expect(rig.hardware.states[Fixtures.studio.key] == Fixtures.studioState)
        #expect(rig.autoDim.status.displayName == nil)
        #expect(rig.autoDim.displayChoices.selected == Fixtures.dell.key)
        #expect(rig.autoDim.displayChoices.choices.last?.isAvailable == false)
    }

    @Test func plugAndUnplugUpdateTheList() {
        let rig = make()
        defer { rig.suite.remove() }

        rig.hardware.displays = [Fixtures.studio]
        rig.display.displaysChanged()
        #expect(rig.autoDim.displayChoices.choices.map(\.key) == [Fixtures.studio.key])

        rig.hardware.displays = [Fixtures.studio, Fixtures.dell]
        rig.display.displaysChanged()
        #expect(rig.autoDim.displayChoices.choices.map(\.key) == [Fixtures.studio.key, Fixtures.dell.key])
    }

    @Test func aDisplayThatIsNotListedCannotBeChosen() {
        let rig = make()
        defer { rig.suite.remove() }

        rig.autoDim.chooseDisplay(Fixtures.virtual.key)

        #expect(rig.settings.chosenDisplay == ChosenDisplay(Fixtures.studio))
        #expect(rig.autoDim.displayChoices.selected == Fixtures.studio.key)
    }

    // MARK: Settings, shared with the menu and with Backup & Restore

    @Test func settingsAndTheMenuFollowEachOther() throws {
        let rig = make()
        defer { rig.suite.remove() }
        let state = { StatusMenu.State(appName: "Display Control", status: rig.autoDim.status) }
        let menu = NSMenu()
        for item in StatusMenu.appItems(
            state(), onAllowInputMonitoring: {}, onAutoDim: { rig.autoDim.autoDim = $0 },
            onDarkNow: {}, onLightNow: {}, onDimAfter: { rig.autoDim.dimAfterMinutes = $0 }
        ) { menu.addItem(item) }
        rig.autoDim.onChange = { StatusMenu.apply(state(), to: menu) }
        let autoDimItem = try #require(menu.items.first { $0.title == L("app.menu.turnAutoDimOff") })
        let dimAfter = try #require(menu.items.first { $0.title == L("app.menu.dimAfter") }?.submenu)

        // What the Dark When Away switch and the Go dark after popup write.
        rig.autoDim.autoDim = false
        rig.autoDim.dimAfterMinutes = 15
        #expect(autoDimItem.title == L("app.menu.turnAutoDimOn"))
        #expect(dimAfter.items.filter { $0.state == .on }.map(\.tag) == [15])

        // The menu, read back where the Settings controls read.
        let sixty = try #require(dimAfter.items.first { $0.tag == 60 })
        for item in [autoDimItem, sixty] { _ = item.target?.perform(item.action, with: item) }
        #expect(rig.autoDim.autoDim)
        #expect(rig.autoDim.dimAfterMinutes == 60)
    }

    @Test func theChosenDisplayPersists() {
        let rig = make()
        defer { rig.suite.remove() }

        rig.autoDim.chooseDisplay(Fixtures.dell.key)
        let relaunched = SettingsModel(suiteName: rig.suite.name, setLoginItem: { _ in })

        #expect(relaunched.chosenDisplay == ChosenDisplay(Fixtures.dell))
    }

    @Test func settingsFromBeforeTheDisplayChoiceStillLoad() throws {
        let suite = TestSuite()
        defer { suite.remove() }
        let old = #"{"launchAtLogin":false,"showInMenuBar":true,"autoDim":false,"dimAfterMinutes":10}"#
        try #require(UserDefaults(suiteName: suite.name)).set(Data(old.utf8), forKey: "settings.v1")

        let model = SettingsModel(suiteName: suite.name, setLoginItem: { _ in })

        #expect(model.chosenDisplay == nil)
        #expect(!model.autoDim)
        #expect(model.dimAfterMinutes == 10)
    }

    @Test func aRestoredBackupRoundTripsTheNewSettings() throws {
        let rig = make()
        defer { rig.suite.remove() }
        rig.autoDim.chooseDisplay(Fixtures.dell.key)
        rig.autoDim.autoDim = false
        rig.autoDim.dimAfterMinutes = 30
        // Backup & Restore copies the settings suite as it is stored.
        let saved = try #require(UserDefaults(suiteName: rig.suite.name)?.data(forKey: "settings.v1"))
        let restoredSuite = TestSuite()
        defer { restoredSuite.remove() }
        try #require(UserDefaults(suiteName: restoredSuite.name)).set(saved, forKey: "settings.v1")

        let restored = SettingsModel(suiteName: restoredSuite.name, setLoginItem: { _ in })

        #expect(restored.chosenDisplay == ChosenDisplay(Fixtures.dell))
        #expect(!restored.autoDim)
        #expect(restored.dimAfterMinutes == 30)
    }
}
