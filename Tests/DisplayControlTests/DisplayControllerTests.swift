import Testing
@testable import DisplayControl

@MainActor
struct DisplayControllerTests {
    private func make(
        _ displays: [(ConnectedDisplay, DisplayState)] = [(Fixtures.studio, Fixtures.studioState)],
        saved: SavedDarkState? = nil
    ) -> (DisplayController, FakeDisplayHardware, MemoryDarkStateStore) {
        let hardware = FakeDisplayHardware(displays)
        let store = MemoryDarkStateStore(saved)
        return (DisplayController(hardware: hardware, store: store), hardware, store)
    }

    @Test func darkThenLightReturnsTheStartingState() {
        let (controller, hardware, _) = make()

        controller.darkNow()
        #expect(controller.isDark)
        controller.lightNow()

        #expect(!controller.isDark)
        #expect(hardware.states[Fixtures.studio.key] == Fixtures.studioState)
    }

    @Test func darkSavesFirstThenAutoBrightnessOffBrightnessZeroGammaZeroed() {
        let (controller, hardware, store) = make()

        controller.darkNow()

        let key = Fixtures.studio.key
        #expect(store.saved == SavedDarkState(display: key, name: "Studio Display", state: Fixtures.studioState))
        #expect(hardware.calls == [
            .setAutoBrightness(key, false),
            .setBrightness(key, 0),
            .setGamma(key, GammaTable(red: [0, 0, 0], green: [0, 0, 0], blue: [0, 0, 0])),
        ])
    }

    @Test func lightRestoresAutoBrightnessThenBrightnessThenGammaThenClears() {
        let (controller, hardware, store) = make()
        controller.darkNow()
        hardware.clearCalls()

        controller.lightNow()

        let key = Fixtures.studio.key
        #expect(hardware.calls == [
            .setAutoBrightness(key, true),
            .setBrightness(key, 0.421),
            .setGamma(key, Fixtures.ramp),
        ])
        #expect(store.saved == nil)
    }

    @Test func displayWithoutAutoBrightnessSkipsThatSetting() {
        let (controller, hardware, _) = make([(Fixtures.dell, Fixtures.dellState)])

        controller.darkNow()
        controller.lightNow()

        #expect(!hardware.calls.contains { if case .setAutoBrightness = $0 { true } else { false } })
        #expect(hardware.states[Fixtures.dell.key] == Fixtures.dellState)
    }

    @Test func secondDarkKeepsTheOriginalSavedState() {
        let (controller, hardware, store) = make()
        controller.darkNow()
        hardware.clearCalls()

        controller.darkNow()

        #expect(store.saved?.state == Fixtures.studioState)
        #expect(hardware.calls.isEmpty)
        controller.lightNow()
        #expect(hardware.states[Fixtures.studio.key] == Fixtures.studioState)
    }

    @Test func lightWithNothingSavedDoesNothing() {
        let (controller, hardware, _) = make()

        controller.lightNow()

        #expect(hardware.calls.isEmpty)
        #expect(!controller.isDark)
    }

    @Test func noDarkWhenTheSavedStateCannotBeWritten() {
        let (controller, hardware, store) = make()
        store.failSaves = true

        controller.darkNow()

        #expect(!controller.isDark)
        #expect(hardware.calls.isEmpty)
    }

    @Test func launchWithSavedStateRestoresTheDisplay() {
        // The previous run went Dark and was killed: the display is still at 0, gamma reset by
        // macOS when the process died.
        var darkened = Fixtures.studioState
        darkened.autoBrightness = false
        darkened.brightness = 0
        let saved = SavedDarkState(display: Fixtures.studio.key, name: "Studio Display", state: Fixtures.studioState)
        let (controller, hardware, store) = make([(Fixtures.studio, darkened)], saved: saved)
        #expect(controller.isDark)

        controller.lightNow()

        #expect(hardware.states[Fixtures.studio.key] == Fixtures.studioState)
        #expect(store.saved == nil)
        #expect(!controller.isDark)
    }

    @Test func savedStateIsNeverAppliedToADifferentDisplay() {
        let saved = SavedDarkState(display: Fixtures.studio.key, name: "Studio Display", state: Fixtures.studioState)
        let (controller, hardware, store) = make([(Fixtures.dell, Fixtures.dellState)], saved: saved)

        controller.lightNow()
        controller.darkNow()

        #expect(hardware.calls.isEmpty)
        #expect(store.saved == saved)
        #expect(controller.isDark)
        #expect(controller.displayName == "Studio Display")
    }

    @Test func unpluggedDarkDisplayIsRestoredWhenItReturns() {
        let (controller, hardware, store) = make([
            (Fixtures.studio, Fixtures.studioState), (Fixtures.dell, Fixtures.dellState),
        ])
        controller.darkNow()
        let studio = hardware.displays.removeFirst()
        controller.displaysChanged()

        controller.lightNow()
        #expect(controller.isDark)
        #expect(store.saved != nil)
        #expect(hardware.states[Fixtures.dell.key] == Fixtures.dellState)

        // It comes back with a new session id.
        var returned = studio
        returned.displayID = 42
        hardware.displays.append(returned)
        controller.displaysChanged()

        #expect(!controller.isDark)
        #expect(hardware.states[Fixtures.studio.key] == Fixtures.studioState)
    }

    @Test func launchWhileTheDarkDisplayIsAwayRestoresItWhenItReturns() {
        let saved = SavedDarkState(display: Fixtures.studio.key, name: "Studio Display", state: Fixtures.studioState)
        let (controller, hardware, _) = make([(Fixtures.dell, Fixtures.dellState)], saved: saved)
        hardware.states[Fixtures.studio.key] = DisplayState(autoBrightness: false, brightness: 0, gamma: Fixtures.ramp)
        controller.lightNow()

        hardware.displays.append(Fixtures.studio)
        controller.displaysChanged()

        #expect(!controller.isDark)
        #expect(hardware.states[Fixtures.studio.key] == Fixtures.studioState)
    }

    @Test func anUnrelatedDisplayChangeKeepsTheDisplayDark() {
        let (controller, hardware, _) = make([(Fixtures.studio, Fixtures.studioState)])
        controller.darkNow()
        hardware.clearCalls()

        hardware.displays.append(Fixtures.dell)
        hardware.states[Fixtures.dell.key] = Fixtures.dellState
        controller.displaysChanged()

        #expect(controller.isDark)
        #expect(hardware.calls.isEmpty)
    }

    @Test func changesAreReported() {
        let (controller, _, _) = make()
        var changes = 0
        controller.onChange = { changes += 1 }

        controller.darkNow()
        controller.darkNow()
        controller.lightNow()
        controller.lightNow()

        #expect(changes == 2)
    }

    @Test func darkNowAppliesOnlyWhenLightWithAControllableDisplay() {
        let (controller, _, _) = make()
        #expect(controller.canGoDark)
        controller.darkNow()
        #expect(!controller.canGoDark)

        let (virtualOnly, _, _) = make([(Fixtures.virtual, Fixtures.dellState)])
        #expect(!virtualOnly.canGoDark)
        #expect(virtualOnly.displayName == nil)
    }

    @Test func aFailedRestoreWriteKeepsTheSavedStateForARetry() {
        let (controller, hardware, store) = make()
        controller.darkNow()
        hardware.failingWrite = "brightness"

        controller.lightNow()

        #expect(controller.isDark)
        #expect(store.saved?.state == Fixtures.studioState)

        hardware.failingWrite = nil
        controller.lightNow()
        #expect(!controller.isDark)
        #expect(hardware.states[Fixtures.studio.key] == Fixtures.studioState)
    }

    @Test func aDisplayAnotherCopyAlreadyDarkenedIsNotDarkenedAgain() {
        var alreadyDark = Fixtures.studioState
        alreadyDark.brightness = 0
        alreadyDark.gamma = Fixtures.ramp.zeroed
        let (controller, hardware, store) = make([(Fixtures.studio, alreadyDark)])

        controller.darkNow()

        #expect(!controller.isDark)
        #expect(store.saved == nil)
        #expect(hardware.calls.isEmpty)
    }

    @Test func aQuickUnplugAndReturnStillRestores() {
        let (controller, hardware, _) = make()
        controller.darkNow()

        // macOS reports the removal; the settled check runs only after the display is back.
        let studio = hardware.displays.removeFirst()
        controller.noteDisplayChange()
        hardware.displays.append(studio)
        controller.displaysChanged()

        #expect(!controller.isDark)
        #expect(hardware.states[Fixtures.studio.key] == Fixtures.studioState)
    }

    @Test func aFailedDarkWriteRollsBackToLight() {
        let (controller, hardware, store) = make()
        hardware.failingWrite = "gamma"
        hardware.failOnce = true

        controller.darkNow()

        #expect(!controller.isDark)
        #expect(store.saved == nil)
        #expect(hardware.states[Fixtures.studio.key] == Fixtures.studioState)
    }

    @Test func aRestoreThatFailedAtLaunchIsRetriedOnTheNextDisplayChange() {
        var darkened = Fixtures.studioState
        darkened.autoBrightness = false
        darkened.brightness = 0
        let saved = SavedDarkState(display: Fixtures.studio.key, name: "Studio Display", state: Fixtures.studioState)
        let (controller, hardware, _) = make([(Fixtures.studio, darkened)], saved: saved)
        hardware.failingWrite = "brightness"
        controller.lightNow()
        #expect(controller.isDark)

        hardware.failingWrite = nil
        controller.displaysChanged()

        #expect(!controller.isDark)
        #expect(hardware.states[Fixtures.studio.key] == Fixtures.studioState)
    }

    @Test func aSavedStateThatCannotBeDeletedStaysDarkSoTheNextLaunchCannotReapplyIt() {
        let (controller, hardware, store) = make()
        controller.darkNow()
        store.failClears = true

        controller.lightNow()

        // The display is back, but the app still holds the record and retries the delete.
        #expect(hardware.states[Fixtures.studio.key] == Fixtures.studioState)
        #expect(controller.isDark)
        store.failClears = false
        controller.lightNow()
        #expect(!controller.isDark)
        #expect(store.saved == nil)
    }

    @Test func aFailedDarkWhoseRollbackAlsoFailsStaysDarkWithItsSavedState() {
        let (controller, hardware, store) = make()
        hardware.failingWrite = "gamma"

        controller.darkNow()

        #expect(controller.isDark)
        #expect(store.saved?.state == Fixtures.studioState)
    }

    @Test func aSecondCopyLeavesTheRunningCopysSavedStateAlone() {
        let saved = SavedDarkState(display: Fixtures.studio.key, name: "Studio Display", state: Fixtures.studioState)
        let hardware = FakeDisplayHardware([(Fixtures.studio, Fixtures.studioState)])
        let store = MemoryDarkStateStore(saved)
        let controller = DisplayController(hardware: hardware, store: store, adoptSavedState: false)

        controller.lightNow()        // launch
        controller.displaysChanged()

        #expect(!controller.isDark)
        #expect(hardware.calls.isEmpty)
        #expect(store.saved == saved)
    }
}
