import AppKit
import Testing
import DragonKit
@testable import DisplayControl

@MainActor
struct StatusMenuTests {
    private let light = StatusMenu.State(
        appName: "Display Control",
        status: AutoDimStatus(
            isDark: false, displayName: "Studio Display", autoDim: true, dimAfterMinutes: 5,
            needsInputMonitoring: false, canGoDark: true
        )
    )
    private let dark = StatusMenu.State(
        appName: "Display Control",
        status: AutoDimStatus(
            isDark: true, displayName: "Studio Display", autoDim: true, dimAfterMinutes: 5,
            needsInputMonitoring: false, canGoDark: false
        )
    )

    private func appItems(_ state: StatusMenu.State) -> [NSMenuItem] {
        StatusMenu.appItems(
            state, onAllowInputMonitoring: {}, onAutoDim: { _ in }, onDarkNow: {}, onLightNow: {}, onDimAfter: { _ in }
        )
    }

    /// Each shown item's subtitle, nil-free, in order.
    private func subtitles(_ items: [NSMenuItem]) -> [String] {
        items.filter { !$0.isHidden }.compactMap(\.subtitle)
    }

    /// The Dim After submenu as a user sees it, a checkmark before the current value.
    private func dimAfterChoices(_ items: [NSMenuItem]) -> [String] {
        let submenu = items.first { $0.submenu != nil }?.submenu?.items ?? []
        return submenu.map { ($0.state == .on ? "✓ " : "") + $0.title }
    }

    /// The items a user sees, with each item's enabled state.
    private func shown(_ items: [NSMenuItem]) -> [String] {
        items.filter { !$0.isHidden }.map { $0.isSeparatorItem ? "---" : "\($0.title)\($0.isEnabled ? "" : " (off)")" }
    }

    private func config(debug: Bool = false) -> DragonAppMenu.Config {
        StatusMenu.dragonConfig(
            appName: "Display Control",
            isDebugBuild: debug,
            onAbout: {},
            onSettings: {},
            onCheckForUpdates: {}
        )
    }

    @Test func settingsAppearsExactlyOnce() {
        let menu = StatusMenu.build(appItems: appItems(light), dragon: config())
        let settings = menu.items.filter { $0.keyEquivalent == "," }
        #expect(settings.count == 1)
    }

    @Test func appItemsComeFirstThenSeparatorThenDragonBlock() {
        let appItems = appItems(light)
        let menu = StatusMenu.build(appItems: appItems, dragon: config())
        let dragon = DragonAppMenu.items(config())

        #expect(Array(menu.items.prefix(appItems.count)) == appItems)
        #expect(menu.items[appItems.count].isSeparatorItem)
        #expect(menu.items.dropFirst(appItems.count + 1).map(\.title) == dragon.map(\.title))
        // About, Check for Updates…, Settings…, separator, Quit.
        #expect(dragon.count == 5)
        #expect(menu.items.last?.keyEquivalent == "q")
    }

    @Test func debugBuildDropsOnlyCheckForUpdates() {
        let release = StatusMenu.build(appItems: [], dragon: config(debug: false)).items.map(\.title)
        let debug = StatusMenu.build(appItems: [], dragon: config(debug: true)).items.map(\.title)
        // Release: separator, About, Check for Updates…, Settings…, separator, Quit.
        // Debug is the same list without the item at index 2.
        #expect(release.count == 6)
        var expected = release
        if expected.count > 2 { expected.remove(at: 2) }
        #expect(debug == expected)
    }

    @Test func onAndLitShowsTheDelayAndTurnOffAction() {
        LocalizationManager.shared.appStringsBundle = AppResources.stringsBundle
        let items = appItems(light)

        #expect(shown(items) == [
            "Dark When Away: On (off)", "Turn Off Dark When Away", "Go Dark After", "---", "Dark Now", "Light Now (off)",
        ])
        #expect(subtitles(items) == ["Goes dark after 5 minutes away"])
        #expect(items[2].state == .off)
        #expect(items[2].image == nil)
    }

    @Test func darkStateGreysDarkNow() {
        LocalizationManager.shared.appStringsBundle = AppResources.stringsBundle
        let items = appItems(dark)
        #expect(shown(items) == [
            "Dark When Away: On (off)", "Turn Off Dark When Away", "Go Dark After", "---", "Dark Now (off)", "Light Now",
        ])
        #expect(subtitles(items) == ["Studio Display is dark · Touch a key to light it"])
    }

    @Test func noControllableDisplayGreysBoth() {
        LocalizationManager.shared.appStringsBundle = AppResources.stringsBundle
        var none = light
        none.status.displayName = nil
        none.status.canGoDark = false
        let items = appItems(none)
        #expect(shown(items) == [
            "Dark When Away: On (off)", "Turn Off Dark When Away", "Go Dark After", "---", "Dark Now (off)", "Light Now (off)",
        ])
        #expect(subtitles(items) == ["No display to dim"])
    }

    @Test(arguments: [false, true])
    func missingInputMonitoringPausesAndStillLetsYouTurnItOff(isDark: Bool) {
        LocalizationManager.shared.appStringsBundle = AppResources.stringsBundle
        var state = isDark ? dark : light
        state.status.needsInputMonitoring = true
        var changes: [Bool] = []
        let items = StatusMenu.appItems(
            state, onAllowInputMonitoring: {}, onAutoDim: { changes.append($0) },
            onDarkNow: {}, onLightNow: {}, onDimAfter: { _ in }
        )

        #expect(shown(items) == [
            "Dark When Away: Paused (off)", "Allow Input Monitoring…", "Turn Off Dark When Away",
            "Go Dark After", "---", "Dark Now (off)", isDark ? "Light Now" : "Light Now (off)",
        ])
        #expect(subtitles(items) == ["Needs Input Monitoring to notice you're back"])
        #expect(items[1].image != nil)
        #expect(items[2].state == .off)
        #expect(items[2].image == nil)
        _ = items[2].target?.perform(items[2].action, with: items[2])
        #expect(changes == [false])
    }

    @Test func aDisplayAnotherCopyHasDarkSaysSoAndOffersNoDarkNow() {
        LocalizationManager.shared.appStringsBundle = AppResources.stringsBundle
        var state = light
        state.status.heldElsewhere = true
        let items = appItems(state)

        #expect(shown(items) == [
            "Dark When Away: On (off)", "Turn Off Dark When Away", "Go Dark After", "---", "Dark Now (off)", "Light Now (off)",
        ])
        #expect(subtitles(items) == ["Another copy of Display Control is dimming this display"])
    }

    @Test(arguments: [false, true])
    func aMonitorThatFailedToOpenShowsAutoDimPausedWithoutAskingForThePermission(isDark: Bool) {
        LocalizationManager.shared.appStringsBundle = AppResources.stringsBundle
        var state = isDark ? dark : light
        state.status.isWatching = false
        state.status.canGoDark = false
        let items = appItems(state)

        #expect(shown(items) == [
            "Dark When Away: Paused (off)", "Turn Off Dark When Away", "Go Dark After", "---",
            "Dark Now (off)", isDark ? "Light Now" : "Light Now (off)",
        ])
        #expect(subtitles(items) == ["Can't watch the keyboard and trackpad right now"])
    }

    @Test func anUnreadableSavedStateSaysAutoDimIsPausedAndWhy() {
        LocalizationManager.shared.appStringsBundle = AppResources.stringsBundle
        var state = light
        state.status.savedStateUnreadable = true
        state.status.canGoDark = false
        let items = appItems(state)

        #expect(shown(items) == [
            "Dark When Away: Paused (off)", "Turn Off Dark When Away", "Go Dark After", "---", "Dark Now (off)", "Light Now (off)",
        ])
        #expect(subtitles(items) == [
            "Display Control can't read the settings it saved to restore this display. It keeps trying.",
        ])
        #expect(items[2].state == .off)
        #expect(items[2].image == nil)
        #expect(items.first { $0.submenu != nil }?.submenu?.items.allSatisfy(\.isEnabled) == true)
    }

    @Test func anOpenMenuReturnsToItsUsualTextOnceTheSavedStateIsRead() {
        LocalizationManager.shared.appStringsBundle = AppResources.stringsBundle
        let menu = StatusMenu.build(appItems: appItems(light), dragon: config())
        var unreadable = light
        unreadable.status.savedStateUnreadable = true
        unreadable.status.canGoDark = false

        StatusMenu.apply(unreadable, to: menu)
        #expect(Array(shown(menu.items).prefix(1)) == ["Dark When Away: Paused (off)"])

        StatusMenu.apply(light, to: menu)
        #expect(Array(shown(menu.items).prefix(3)) == ["Dark When Away: On (off)", "Turn Off Dark When Away", "Go Dark After"])
        #expect(subtitles(menu.items) == ["Goes dark after 5 minutes away"])
    }

    @Test func allowInputMonitoringRunsItsAction() {
        var ran = 0
        var state = light
        state.status.needsInputMonitoring = true
        let items = StatusMenu.appItems(
            state, onAllowInputMonitoring: { ran += 1 }, onAutoDim: { _ in }, onDarkNow: {}, onLightNow: {}, onDimAfter: { _ in }
        )

        _ = items[1].target?.perform(items[1].action, with: items[1])

        #expect(ran == 1)
    }

    @Test func anOpenMenuSwitchesToAndFromThePermissionMissingState() {
        LocalizationManager.shared.appStringsBundle = AppResources.stringsBundle
        let menu = StatusMenu.build(appItems: appItems(light), dragon: config())
        var missing = light
        missing.status.needsInputMonitoring = true

        StatusMenu.apply(missing, to: menu)
        #expect(Array(shown(menu.items).prefix(2)) == ["Dark When Away: Paused (off)", "Allow Input Monitoring…"])

        StatusMenu.apply(light, to: menu)
        #expect(Array(shown(menu.items).prefix(1)) == ["Dark When Away: On (off)"])
        #expect(subtitles(menu.items) == ["Goes dark after 5 minutes away"])
    }

    @Test func anOpenMenuUpdatesInPlace() {
        LocalizationManager.shared.appStringsBundle = AppResources.stringsBundle
        let menu = StatusMenu.build(appItems: appItems(light), dragon: config())
        let before = menu.items

        StatusMenu.apply(dark, to: menu)

        #expect(menu.items == before)
        #expect(Array(shown(menu.items).prefix(5)) == [
            "Dark When Away: On (off)", "Turn Off Dark When Away", "Go Dark After", "---", "Dark Now (off)",
        ])
    }

    @Test func itemsRunTheirActions() {
        var ran: [String] = []
        let items = StatusMenu.appItems(
            light,
            onAllowInputMonitoring: {},
            onAutoDim: { ran.append("autoDim \($0)") },
            onDarkNow: { ran.append("dark") },
            onLightNow: { ran.append("light") },
            onDimAfter: { ran.append("dimAfter \($0)") }
        )

        for item in [items[2], items[5], items[6]] { _ = item.target?.perform(item.action, with: item) }
        for choice in items[3].submenu?.items ?? [] { _ = choice.target?.perform(choice.action, with: choice) }

        #expect(ran == [
            "autoDim false", "dark", "light",
            "dimAfter 1", "dimAfter 2", "dimAfter 5", "dimAfter 10", "dimAfter 15", "dimAfter 30", "dimAfter 60",
        ])
    }

    @Test func autoDimOffShowsItInTheStateLineAndTurnsBackOn() {
        LocalizationManager.shared.appStringsBundle = AppResources.stringsBundle
        var off = light
        off.status.autoDim = false
        var turnedOn: [Bool] = []
        let items = StatusMenu.appItems(
            off, onAllowInputMonitoring: {}, onAutoDim: { turnedOn.append($0) }, onDarkNow: {}, onLightNow: {}, onDimAfter: { _ in }
        )

        #expect(shown(items) == [
            "Dark When Away: Off (off)", "Turn On Dark When Away", "Go Dark After", "---", "Dark Now", "Light Now (off)",
        ])
        #expect(subtitles(items) == ["The display stays lit"])
        let autoDim = items[2]
        #expect(autoDim.state == .off)
        #expect(autoDim.image == nil)
        _ = autoDim.target?.perform(autoDim.action, with: autoDim)
        #expect(turnedOn == [true])
    }

    @Test func darkWithAutoDimOffStillSaysHowToLightIt() {
        LocalizationManager.shared.appStringsBundle = AppResources.stringsBundle
        var state = dark
        state.status.autoDim = false
        #expect(subtitles(appItems(state)) == ["Studio Display is dark · Touch a key to light it"])
    }

    @Test func waitingForLocalInputSaysSoInsteadOfACountdown() {
        LocalizationManager.shared.appStringsBundle = AppResources.stringsBundle
        var state = light
        state.status.waitsForLocalInput = true
        #expect(subtitles(appItems(state)) == ["Counts down again after you touch a key, the trackpad or the mouse"])
    }

    @Test func lightStateLineSaysMinuteForOne() {
        LocalizationManager.shared.appStringsBundle = AppResources.stringsBundle
        var state = light
        state.status.dimAfterMinutes = 1
        #expect(subtitles(appItems(state)) == ["Goes dark after 1 minute away"])
    }

    @Test func dimAfterListsEveryChoiceWithACheckmarkOnTheCurrentOne() {
        LocalizationManager.shared.appStringsBundle = AppResources.stringsBundle
        var state = light
        state.status.dimAfterMinutes = 15
        let items = appItems(state)

        #expect(dimAfterChoices(items) == [
            "1 Minute", "2 Minutes", "5 Minutes", "10 Minutes", "✓ 15 Minutes", "30 Minutes", "60 Minutes",
        ])
        #expect(items.first { $0.submenu != nil }?.image != nil)
        #expect(items.first { $0.submenu != nil }?.submenu?.items.allSatisfy(\.isEnabled) == true)
    }

    @Test func anOpenMenuMovesTheCheckmarks() {
        LocalizationManager.shared.appStringsBundle = AppResources.stringsBundle
        let items = appItems(light)
        let menu = StatusMenu.build(appItems: items, dragon: config())
        var changed = light
        changed.status.dimAfterMinutes = 60
        changed.status.autoDim = false

        StatusMenu.apply(changed, to: menu)

        #expect(dimAfterChoices(items).filter { $0.hasPrefix("✓") } == ["✓ 60 Minutes"])
        #expect(items[2].title == "Turn On Dark When Away")
        #expect(items[2].state == .off)
    }

    @Test func iconGlyphPrecedenceAcrossAllStates() {
        for dark in [false, true] {
            for autoDim in [false, true] {
                for blocked in [false, true] {
                    let expected: StatusIcon.Glyph = blocked ? .blocked : dark ? .dark : autoDim ? .light : .autoDimOff
                    #expect(StatusIcon.glyph(dark: dark, autoDim: autoDim, blocked: blocked) == expected)
                }
            }
        }
    }

    @Test func missingInputMonitoringAndAnUnreadableSavedStateBothBlockAutoDim() {
        var status = light.status
        #expect(!status.isBlocked)
        status.needsInputMonitoring = true
        #expect(status.isBlocked)
        status.needsInputMonitoring = false
        status.savedStateUnreadable = true
        #expect(status.isBlocked)
    }

    @Test func autoDimOffIconIsAnOutlineWithADiagonalSlash() {
        let icon = StatusIcon.image(.autoDimOff)
        #expect(icon.isTemplate)
        // The slash crosses the middle of the screen; the corners off the slash stay empty.
        #expect(alpha(icon, x: 9, fromTop: 7) > 0.5)
        #expect(alpha(icon, x: 13, fromTop: 5) < 0.1)
        #expect(alpha(icon, x: 4, fromTop: 10) < 0.1)
        // The light icon has nothing there.
        #expect(alpha(StatusIcon.image(.light), x: 9, fromTop: 7) < 0.1)
    }

    @Test func iconIsATemplateWithAnEmptyLightScreenAndAFilledDarkScreen() {
        let lightIcon = StatusIcon.image(dark: false)
        let darkIcon = StatusIcon.image(dark: true)

        #expect(lightIcon.isTemplate && darkIcon.isTemplate)
        #expect(screenCenterAlpha(lightIcon) < 0.1)
        #expect(screenCenterAlpha(darkIcon) > 0.9)
    }

    @Test func blockedShowsAnExclamationInAnOutlineEvenWhileDark() {
        for dark in [false, true] {
            let icon = StatusIcon.image(dark: dark, blocked: true)
            #expect(icon.isTemplate)
            // The "!" bar runs down the middle; beside it the screen is empty.
            #expect(alpha(icon, x: 9, fromTop: 5) > 0.9)
            #expect(alpha(icon, x: 5, fromTop: 5) < 0.1)
        }
    }

    private func alpha(_ image: NSImage, x: Int, fromTop y: Int) -> CGFloat {
        let size = image.size
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return -1 }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        return rep.colorAt(x: x, y: y)?.alphaComponent ?? -1
    }

    /// Alpha at the middle of the screen area (above the stand), drawn at 1x.
    private func screenCenterAlpha(_ image: NSImage) -> CGFloat {
        let size = image.size
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return -1 }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        // Bitmap rows run top-down; the screen sits in the upper part of the glyph.
        return rep.colorAt(x: Int(size.width / 2), y: Int(size.height * 0.4))?.alphaComponent ?? -1
    }
}
