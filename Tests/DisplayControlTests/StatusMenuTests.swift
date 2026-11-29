import AppKit
import Testing
import DragonKit
@testable import DisplayControl

@MainActor
struct StatusMenuTests {
    private let light = StatusMenu.State(
        appName: "Display Control", displayName: "Studio Display", isDark: false, canGoDark: true, needsInputMonitoring: false
    )
    private let dark = StatusMenu.State(
        appName: "Display Control", displayName: "Studio Display", isDark: true, canGoDark: false, needsInputMonitoring: false
    )

    private func appItems(_ state: StatusMenu.State) -> [NSMenuItem] {
        StatusMenu.appItems(state, onAllowInputMonitoring: {}, onDarkNow: {}, onLightNow: {})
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

    @Test func lightStateLineThenSeparatorThenDarkNowThenGreyedLightNow() {
        LocalizationManager.shared.appStringsBundle = AppResources.stringsBundle
        let items = appItems(light)

        #expect(shown(items) == ["Studio Display is light (off)", "---", "Dark Now", "Light Now (off)"])
        #expect(items.filter { $0.action != nil }.allSatisfy { $0.image != nil })
        #expect(items.allSatisfy { $0.subtitle == nil })
    }

    @Test func darkStateGreysDarkNow() {
        LocalizationManager.shared.appStringsBundle = AppResources.stringsBundle
        #expect(shown(appItems(dark)) == ["Studio Display is dark (off)", "---", "Dark Now (off)", "Light Now"])
    }

    @Test func noControllableDisplayGreysBoth() {
        LocalizationManager.shared.appStringsBundle = AppResources.stringsBundle
        let none = StatusMenu.State(
            appName: "Display Control", displayName: nil, isDark: false, canGoDark: false, needsInputMonitoring: false
        )
        #expect(shown(appItems(none)) == ["No display to dim (off)", "---", "Dark Now (off)", "Light Now (off)"])
    }

    @Test(arguments: [false, true])
    func missingInputMonitoringPausesAndOffersAllowFirst(isDark: Bool) {
        LocalizationManager.shared.appStringsBundle = AppResources.stringsBundle
        var state = isDark ? dark : light
        state.needsInputMonitoring = true
        let items = appItems(state)

        #expect(shown(items) == [
            "Allow Input Monitoring…", "Auto-dim is paused (off)", "---", "Dark Now (off)", "Light Now (off)",
        ])
        let stateLine = items.first { $0.title == "Auto-dim is paused" }
        #expect(stateLine?.subtitle == "Display Control needs Input Monitoring to notice when you're back at the desk.")
        #expect(items[0].image != nil)
    }

    @Test func allowInputMonitoringRunsItsAction() {
        var ran = 0
        var state = light
        state.needsInputMonitoring = true
        let items = StatusMenu.appItems(state, onAllowInputMonitoring: { ran += 1 }, onDarkNow: {}, onLightNow: {})

        _ = items[0].target?.perform(items[0].action, with: items[0])

        #expect(ran == 1)
    }

    @Test func anOpenMenuSwitchesToAndFromThePermissionMissingState() {
        LocalizationManager.shared.appStringsBundle = AppResources.stringsBundle
        let menu = StatusMenu.build(appItems: appItems(light), dragon: config())
        var missing = light
        missing.needsInputMonitoring = true

        StatusMenu.apply(missing, to: menu)
        #expect(Array(shown(menu.items).prefix(2)) == ["Allow Input Monitoring…", "Auto-dim is paused (off)"])

        StatusMenu.apply(light, to: menu)
        #expect(Array(shown(menu.items).prefix(1)) == ["Studio Display is light (off)"])
        #expect(menu.items.allSatisfy { $0.subtitle == nil })
    }

    @Test func anOpenMenuUpdatesInPlace() {
        LocalizationManager.shared.appStringsBundle = AppResources.stringsBundle
        let menu = StatusMenu.build(appItems: appItems(light), dragon: config())
        let before = menu.items

        StatusMenu.apply(dark, to: menu)

        #expect(menu.items == before)
        #expect(Array(shown(menu.items).prefix(4)) == ["Studio Display is dark (off)", "---", "Dark Now (off)", "Light Now"])
    }

    @Test func itemsRunTheirActions() {
        var ran: [String] = []
        let items = StatusMenu.appItems(
            light, onAllowInputMonitoring: {}, onDarkNow: { ran.append("dark") }, onLightNow: { ran.append("light") }
        )

        for item in items[3...] { _ = item.target?.perform(item.action, with: item) }

        #expect(ran == ["dark", "light"])
    }

    @Test func iconIsATemplateWithAnEmptyLightScreenAndAFilledDarkScreen() {
        let lightIcon = StatusIcon.image(dark: false)
        let darkIcon = StatusIcon.image(dark: true)

        #expect(lightIcon.isTemplate && darkIcon.isTemplate)
        #expect(screenCenterAlpha(lightIcon) < 0.1)
        #expect(screenCenterAlpha(darkIcon) > 0.9)
    }

    @Test func missingInputMonitoringShowsAnExclamationInAnOutlineEvenWhileDark() {
        for dark in [false, true] {
            let icon = StatusIcon.image(dark: dark, needsInputMonitoring: true)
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
