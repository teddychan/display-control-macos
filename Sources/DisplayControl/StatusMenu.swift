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

    /// What the app's own items show.
    struct State: Equatable {
        /// The chosen display's name, or `nil` when no controllable display is connected.
        var displayName: String?
        var isDark: Bool
        var canGoDark: Bool
    }

    private enum Tag: Int {
        case stateLine = 1, darkNow, lightNow
    }

    /// The disabled state line, a separator, Dark Now and Light Now.
    static func appItems(_ state: State, onDarkNow: @escaping () -> Void, onLightNow: @escaping () -> Void) -> [NSMenuItem] {
        let stateLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        stateLine.tag = Tag.stateLine.rawValue
        let dark = ActionMenuItem(title: L("app.menu.darkNow"), symbolName: "moon.fill", handler: onDarkNow)
        dark.tag = Tag.darkNow.rawValue
        let light = ActionMenuItem(title: L("app.menu.lightNow"), symbolName: "sun.max", handler: onLightNow)
        light.tag = Tag.lightNow.rawValue
        let items = [stateLine, .separator(), dark, light]
        update(items, with: state)
        return items
    }

    /// Updates the app's items in place, so an open menu follows a state change.
    static func apply(_ state: State, to menu: NSMenu) {
        update(menu.items, with: state)
    }

    private static func update(_ items: [NSMenuItem], with state: State) {
        for item in items {
            switch Tag(rawValue: item.tag) {
            case .stateLine:
                item.title = stateLine(state)
                item.isEnabled = false
            case .darkNow:
                item.isEnabled = state.canGoDark
            case .lightNow:
                item.isEnabled = state.isDark
            case nil:
                break
            }
        }
    }

    private static func stateLine(_ state: State) -> String {
        guard let name = state.displayName else { return L("app.menu.state.noDisplay") }
        return String(format: L(state.isDark ? "app.menu.state.dark" : "app.menu.state.light"), name)
    }
}

/// A menu item that runs a closure, with its SF Symbol kept visible on macOS 27.
private final class ActionMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, symbolName: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(invoke), keyEquivalent: "")
        target = self
        image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
        keepImageVisible()
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func invoke() { handler() }
}
