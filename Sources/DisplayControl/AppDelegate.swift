import AppKit
import SwiftUI
import DragonKit
import DragonKitUpdates

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = SettingsModel()
    /// One shared updater for the Updates pane and the menu. Sparkle is created lazily and only
    /// started outside Debug builds.
    private let updater = DragonUpdater()
    private var statusItem: NSStatusItem?
    private let selection = SettingsSelection()

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    private var settingsControllerCreated = false
    private var settingsTitle: String {
        String(format: L("app.settings.windowTitle"), AppIdentity.displayName)
    }

    private lazy var settingsController: DragonSettingsWindowController = {
        if selection.paneID == nil { selection.paneID = "general" }
        settingsControllerCreated = true
        return DragonSettingsWindowController(
            title: settingsTitle,
            rootView: SettingsRoot(
                appName: AppIdentity.displayName,
                panesBuilder: { [weak self] in self?.settingsPanes ?? [] },
                selection: selection
            )
        )
    }()

    private var settingsPanes: [AnySettingsPane] {
        SettingsPanes.make(
            generalPane: GeneralPane(model: model),
            backupConfig: BackupConfig(
                appName: AppIdentity.displayName,
                suiteName: SettingsModel.suiteName,
                appVersion: appVersion,
                relaunch: { [weak self] in self?.relaunch() }
            ),
            updater: updater,
            aboutContent: AboutConfig.content,
            uninstallConfig: UninstallConfig(
                appName: AppIdentity.displayName,
                bundleID: AppIdentity.bundleID,
                checklistItems: [
                    L("app.uninstall.item.app"),
                    L("app.uninstall.item.settings"),
                ],
                extraCleanupPaths: [
                    AppIdentity.cachesDirectory,
                    AppIdentity.logsDirectory,
                    AppIdentity.httpStoragesDirectory,
                ],
                // nil in the Debug build, so uninstalling it never touches the Homebrew copy.
                homebrewCask: UninstallConfig.caskToken("display-control", ifBundleIs: AppIdentity.releaseBundleID)
            ),
            onUninstallCancel: { [selection] in selection.paneID = "general" }
        )
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        LocalizationManager.shared.appStringsBundle = AppResources.stringsBundle

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // Per-bundle-id autosave name so Debug and Release builds keep separate menu bar slots.
        item.autosaveName = "StatusItem-\(AppIdentity.bundleID)"
        item.button?.image = NSImage(systemSymbolName: "display", accessibilityDescription: AppIdentity.displayName)
        item.menu = buildMenu()
        item.isVisible = model.showInMenuBar
        statusItem = item

        NotificationCenter.default.addObserver(
            self, selector: #selector(showInMenuBarChanged(_:)),
            name: .displayControlShowInMenuBarChanged, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(languageChanged),
            name: .dragonLanguageChanged, object: nil
        )

        if LaunchPolicy.opensSettingsAtLaunch(showInMenuBar: model.showInMenuBar) {
            settingsController.show()
        }

        // A Debug build never starts Sparkle, so it never reads the production appcast.
        if !DragonAbout.isDebugBuild() {
            updater.start()
        }
    }

    /// Opening the app again (Finder, Spotlight) while it runs shows Settings, so a hidden menu
    /// bar icon never leaves the user without a way in.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return true
    }

    private func buildMenu() -> NSMenu {
        StatusMenu.build(
            appItems: StatusMenu.placeholderItems(),
            dragon: StatusMenu.dragonConfig(
                appName: AppIdentity.displayName,
                isDebugBuild: DragonAbout.isDebugBuild(),
                onAbout: { [weak self] in self?.openAbout() },
                onSettings: { [weak self] in self?.openSettings() },
                onCheckForUpdates: { [weak self] in self?.checkForUpdates() }
            )
        )
    }

    @objc private func languageChanged() {
        statusItem?.menu = buildMenu()
        if settingsControllerCreated {
            settingsController.window?.title = settingsTitle
        }
    }

    @objc private func showInMenuBarChanged(_ note: Notification) {
        statusItem?.isVisible = (note.object as? Bool) ?? true
    }

    private func openSettings() {
        settingsController.show()
    }

    /// About always lands on the About pane, even on the window's first open.
    private func openAbout() {
        selection.paneID = "about"
        settingsController.show()
    }

    private func checkForUpdates() {
        selection.paneID = "updates"
        settingsController.show()
        updater.checkForUpdates()
    }

    private func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        // Quit only once the new copy has launched, so a failed relaunch leaves the app running.
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            guard error == nil else { return }
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}

/// Host-owned Settings selection, so a menu item can open a specific pane.
@MainActor
@Observable
final class SettingsSelection {
    var paneID: String?
}

/// Rebuilds the panes on a language change so host content (About, What's New) re-localizes,
/// and applies `.dragonLocalized()` so the whole window switches language live.
private struct SettingsRoot: View {
    @ObservedObject private var localization = LocalizationManager.shared
    let appName: String
    let panesBuilder: () -> [AnySettingsPane]
    let selection: SettingsSelection

    var body: some View {
        SettingsPaneList(appName: appName, panes: panesBuilder(), selection: selection)
            .dragonLocalized()
    }
}

private struct SettingsPaneList: View {
    let appName: String
    let panes: [AnySettingsPane]
    @Bindable var selection: SettingsSelection

    var body: some View {
        SettingsShell(appName: appName, panes: panes, selection: $selection.paneID)
    }
}
