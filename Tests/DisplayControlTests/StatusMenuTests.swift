import AppKit
import Testing
import DragonKit
@testable import DisplayControl

@MainActor
struct StatusMenuTests {
    private let light = StatusMenu.State(displayName: "Studio Display", isDark: false, canGoDark: true)
    private let dark = StatusMenu.State(displayName: "Studio Display", isDark: true, canGoDark: false)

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
        let menu = StatusMenu.build(appItems: StatusMenu.appItems(light, onDarkNow: {}, onLightNow: {}), dragon: config())
        let settings = menu.items.filter { $0.keyEquivalent == "," }
        #expect(settings.count == 1)
    }

    @Test func appItemsComeFirstThenSeparatorThenDragonBlock() {
        let appItems = StatusMenu.appItems(light, onDarkNow: {}, onLightNow: {})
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
        let items = StatusMenu.appItems(light, onDarkNow: {}, onLightNow: {})

        #expect(items.map(\.title) == ["Studio Display is light", "", "Dark Now", "Light Now"])
        #expect([items[0], items[2], items[3]].map(\.isEnabled) == [false, true, false])
        #expect(items[1].isSeparatorItem)
        #expect(items[2].image != nil && items[3].image != nil)
    }

    @Test func darkStateGreysDarkNow() {
        LocalizationManager.shared.appStringsBundle = AppResources.stringsBundle
        let items = StatusMenu.appItems(dark, onDarkNow: {}, onLightNow: {})

        #expect(items[0].title == "Studio Display is dark")
        #expect([items[0], items[2], items[3]].map(\.isEnabled) == [false, false, true])
    }

    @Test func noControllableDisplayGreysBoth() {
        LocalizationManager.shared.appStringsBundle = AppResources.stringsBundle
        let none = StatusMenu.State(displayName: nil, isDark: false, canGoDark: false)
        let items = StatusMenu.appItems(none, onDarkNow: {}, onLightNow: {})

        #expect(items[0].title == "No display to dim")
        #expect([items[0], items[2], items[3]].map(\.isEnabled) == [false, false, false])
    }

    @Test func anOpenMenuUpdatesInPlace() {
        LocalizationManager.shared.appStringsBundle = AppResources.stringsBundle
        let menu = StatusMenu.build(appItems: StatusMenu.appItems(light, onDarkNow: {}, onLightNow: {}), dragon: config())
        let before = menu.items

        StatusMenu.apply(dark, to: menu)

        #expect(menu.items == before)
        #expect(menu.items[0].title == "Studio Display is dark")
        #expect(menu.items[2].isEnabled == false)
        #expect(menu.items[3].isEnabled == true)
    }

    @Test func itemsRunTheirActions() {
        var ran: [String] = []
        let items = StatusMenu.appItems(light, onDarkNow: { ran.append("dark") }, onLightNow: { ran.append("light") })

        for item in items[2...] { _ = item.target?.perform(item.action, with: item) }

        #expect(ran == ["dark", "light"])
    }

    @Test func iconIsATemplateWithAnEmptyLightScreenAndAFilledDarkScreen() {
        let lightIcon = StatusIcon.image(dark: false)
        let darkIcon = StatusIcon.image(dark: true)

        #expect(lightIcon.isTemplate && darkIcon.isTemplate)
        #expect(screenCenterAlpha(lightIcon) < 0.1)
        #expect(screenCenterAlpha(darkIcon) > 0.9)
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
