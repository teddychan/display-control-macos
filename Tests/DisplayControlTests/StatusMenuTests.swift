import AppKit
import Testing
import DragonKit
@testable import DisplayControl

@MainActor
struct StatusMenuTests {
    private func config(updates: Bool = true) -> DragonAppMenu.Config {
        DragonAppMenu.Config(
            appName: "Display Control",
            onAbout: {},
            onSettings: {},
            onCheckForUpdates: updates ? {} : nil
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

    @Test func debugMenuHasNoCheckForUpdates() {
        let withUpdates = StatusMenu.build(appItems: [], dragon: config(updates: true))
        let without = StatusMenu.build(appItems: [], dragon: config(updates: false))
        #expect(without.items.count == withUpdates.items.count - 1)
    }
}
