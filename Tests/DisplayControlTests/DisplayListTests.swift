import Testing
@testable import DisplayControl

struct DisplayListTests {
    @Test func studioDisplayIsTheDefaultWhenConnected() {
        let displays = [Fixtures.dell, Fixtures.virtual, Fixtures.studio]
        #expect(DisplayList.defaultDisplay(displays) == Fixtures.studio)
    }

    @Test func firstControllableDisplayIsTheDefaultWithoutAStudioDisplay() {
        #expect(DisplayList.defaultDisplay([Fixtures.virtual, Fixtures.dell]) == Fixtures.dell)
    }

    @Test func virtualDisplaysAreNeverListed() {
        #expect(DisplayList.controllable([Fixtures.virtual, Fixtures.dell]) == [Fixtures.dell])
        #expect(DisplayList.defaultDisplay([Fixtures.virtual]) == nil)
    }

    @Test func aStudioDisplayWithoutSettableBrightnessIsSkipped() {
        var studio = Fixtures.studio
        studio.canSetBrightness = false
        #expect(DisplayList.defaultDisplay([studio, Fixtures.dell]) == Fixtures.dell)
    }

    @Test func builtInPanelsAreNeverListed() {
        #expect(DisplayList.controllable([Fixtures.builtIn, Fixtures.dell]) == [Fixtures.dell])
        #expect(DisplayList.defaultDisplay([Fixtures.builtIn]) == nil)
    }

    @Test func twinPanelsThatShareAnIdentityAreNeverListed() {
        var twin = Fixtures.dell
        twin.displayID = 5
        #expect(DisplayList.controllable([Fixtures.dell, twin, Fixtures.studio]) == [Fixtures.studio])
    }
}
