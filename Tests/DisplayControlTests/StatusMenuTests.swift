import AppKit
import Testing
import DragonKit
@testable import DisplayControl

@MainActor
struct StatusMenuTests {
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
        let menu = StatusMenu.build(appItems: StatusMenu.placeholderItems(), dragon: config())
        let settings = menu.items.filter { $0.keyEquivalent == "," }
        #expect(settings.count == 1)
    }

    @Test func appItemsComeFirstThenSeparatorThenDragonBlock() {
        let appItems = StatusMenu.placeholderItems()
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
}
