import AppKit
import DragonKit

/// The status item's menu: the app's own items first, a separator, then the shared Dragon block
/// from `DragonAppMenu.items` (About, Check for Updates…, Settings…, separator, Quit).
///
/// Settings… comes only from the Dragon block. The app's own items never add a second one.
@MainActor
enum StatusMenu {
    static func build(appItems: [NSMenuItem], dragon: DragonAppMenu.Config) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for item in appItems { menu.addItem(item) }
        menu.addItem(.separator())
        for item in DragonAppMenu.items(dragon) { menu.addItem(item) }
        return menu
    }

    /// The Dragon block's config. A Debug build gets no Check for Updates item, so it has no
    /// route to the production appcast at all.
    static func dragonConfig(
        appName: String,
        isDebugBuild: Bool,
        onAbout: @escaping () -> Void,
        onSettings: @escaping () -> Void,
        onCheckForUpdates: @escaping () -> Void
    ) -> DragonAppMenu.Config {
        DragonAppMenu.Config(
            appName: appName,
            onAbout: onAbout,
            onSettings: onSettings,
            onCheckForUpdates: isDebugBuild ? nil : onCheckForUpdates
        )
    }

    /// Placeholder app items until the real menu bar UI lands.
    static func placeholderItems() -> [NSMenuItem] {
        let item = NSMenuItem(title: L("app.menu.placeholder"), action: nil, keyEquivalent: "")
        item.isEnabled = false
        return [item]
    }
}
