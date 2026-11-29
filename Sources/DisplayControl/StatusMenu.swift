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
        /// The running bundle's name, for the permission-missing line.
        var appName: String
        var status: AutoDimStatus
    }

    private enum Tag: Int {
        case stateLine = 1, darkNow, lightNow, allowInputMonitoring, autoDim, dimAfter
    }

    /// Allow Input Monitoring… (shown only while it's missing), the disabled state line, a
    /// separator, Auto-dim, Dark Now, Light Now and the Dim After submenu.
    static func appItems(
        _ state: State,
        onAllowInputMonitoring: @escaping () -> Void,
        onAutoDim: @escaping (Bool) -> Void,
        onDarkNow: @escaping () -> Void,
        onLightNow: @escaping () -> Void,
        onDimAfter: @escaping (Int) -> Void
    ) -> [NSMenuItem] {
        let allow = ActionMenuItem(
            title: L("app.menu.allowInputMonitoring"), symbolName: "lock.shield", handler: onAllowInputMonitoring
        )
        allow.tag = Tag.allowInputMonitoring.rawValue
        let stateLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        stateLine.tag = Tag.stateLine.rawValue
        let autoDim = ActionMenuItem(title: L("app.menu.autoDim"), symbolName: "timer", handler: {})
        // Toggles what the menu shows, which is the state it was last given.
        autoDim.handler = { [unowned autoDim] in onAutoDim(autoDim.state != .on) }
        autoDim.tag = Tag.autoDim.rawValue
        let dark = ActionMenuItem(title: L("app.menu.darkNow"), symbolName: "moon.fill", handler: onDarkNow)
        dark.tag = Tag.darkNow.rawValue
        let light = ActionMenuItem(title: L("app.menu.lightNow"), symbolName: "sun.max", handler: onLightNow)
        light.tag = Tag.lightNow.rawValue
        let dimAfter = NSMenuItem(title: L("app.menu.dimAfter"), action: nil, keyEquivalent: "")
        dimAfter.image = NSImage(systemSymbolName: "hourglass", accessibilityDescription: nil)
        dimAfter.keepImageVisible()
        dimAfter.tag = Tag.dimAfter.rawValue
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        for minutes in DimAfter.choices {
            // The checkmark marks the current value, so the choices carry no symbol.
            let choice = ActionMenuItem(title: minutesTitle(minutes), symbolName: nil) { onDimAfter(minutes) }
            choice.tag = minutes
            submenu.addItem(choice)
        }
        dimAfter.submenu = submenu
        let items = [allow, stateLine, .separator(), autoDim, dark, light, dimAfter]
        update(items, with: state)
        return items
    }

    /// "1 Minute", "5 Minutes", with the shown language's plural rules.
    static func minutesTitle(_ minutes: Int) -> String {
        LCount("app.menu.dimAfter.minutes", minutes)
    }

    /// Updates the app's items in place, so an open menu follows a state change.
    static func apply(_ state: State, to menu: NSMenu) {
        update(menu.items, with: state)
    }

    private static func update(_ items: [NSMenuItem], with state: State) {
        let status = state.status
        for item in items {
            switch Tag(rawValue: item.tag) {
            case .allowInputMonitoring:
                item.isHidden = !status.needsInputMonitoring
                item.isEnabled = true
            case .stateLine:
                item.title = stateLine(state)
                item.subtitle = stateDetail(state)
                item.isEnabled = false
            case .autoDim:
                item.state = status.autoDim ? .on : .off
                item.isEnabled = status.autoDimEnabled
            case .darkNow:
                item.isEnabled = status.darkNowEnabled
            case .lightNow:
                item.isEnabled = status.lightNowEnabled
            case .dimAfter:
                item.isEnabled = true
                for choice in item.submenu?.items ?? [] {
                    choice.state = choice.tag == status.dimAfterMinutes ? .on : .off
                    choice.isEnabled = true
                }
            case nil:
                break
            }
        }
    }

    private static func stateLine(_ state: State) -> String {
        let status = state.status
        if status.isBlocked || !status.isWatching { return L("app.menu.state.paused") }
        guard let name = status.displayName else { return L("app.menu.state.noDisplay") }
        if status.heldElsewhere { return L("app.menu.state.heldElsewhere") }
        return String(format: L(status.isDark ? "app.menu.state.dark" : "app.menu.state.light"), name)
    }

    /// Why auto-dim is paused, for the menu and Settings: Input Monitoring is missing, this
    /// copy's saved state can't be read, or the keyboard and trackpad monitor couldn't open.
    static func pausedDetail(_ status: AutoDimStatus, appName: String) -> String {
        if status.needsInputMonitoring { return String(format: L("app.menu.state.pausedDetail"), appName) }
        if status.savedStateUnreadable {
            return String(format: L("app.menu.state.savedStateUnreadable"), appName)
        }
        return L("app.menu.state.monitorUnavailable")
    }

    private static func stateDetail(_ state: State) -> String? {
        let status = state.status
        if status.isBlocked || !status.isWatching {
            return pausedDetail(status, appName: state.appName)
        }
        guard let name = status.displayName else { return nil }
        if status.heldElsewhere { return name }
        if status.isDark { return L("app.menu.state.darkDetail") }
        if !status.autoDim { return L("app.menu.state.autoDimOff") }
        if status.waitsForLocalInput { return L("app.menu.state.waitingForInput") }
        return LCount("app.menu.state.lightDetail", status.dimAfterMinutes)
    }
}

/// `L` for a string with a count, using the plural rules of the language the app shows, not
/// the Mac's.
@MainActor
func LCount(_ key: String, _ count: Int) -> String {
    String(format: L(key), locale: Locale(identifier: LocalizationManager.shared.localeIdentifier), count)
}

/// A menu item that runs a closure, with its SF Symbol kept visible on macOS 27.
private final class ActionMenuItem: NSMenuItem {
    var handler: () -> Void

    init(title: String, symbolName: String?, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(invoke), keyEquivalent: "")
        target = self
        if let symbolName {
            image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
            keepImageVisible()
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func invoke() { handler() }
}
