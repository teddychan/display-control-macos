import AppKit
import SwiftUI
import DragonKit
import DragonKitUpdates
import os

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let model = SettingsModel()
    /// One shared updater for the Updates pane and the menu. Sparkle is created lazily and only
    /// started outside Debug builds.
    private let updater = DragonUpdater()
    private var statusItem: NSStatusItem?
    private let selection = SettingsSelection()
    private lazy var display = DisplayController(
        hardware: SystemDisplayHardware(),
        store: FileDarkStateStore.appDefault(),
        lock: FileDisplayLock.shared(),
        adoptSavedState: LaunchPolicy.adoptsSavedDisplayState(
            runningCopies: NSRunningApplication.runningApplications(withBundleIdentifier: AppIdentity.bundleID)
                .map(\.processIdentifier),
            currentPID: ProcessInfo.processInfo.processIdentifier
        )
    )
    private var pendingDisplayChange: DispatchWorkItem?
    private let inputAccess = SystemInputMonitoringAccess()
    private lazy var inputMonitoringPermission = InputMonitoringPermission.make(access: inputAccess)
    private lazy var input = LocalInputController(display: display, monitor: LocalInputMonitor(), access: inputAccess)
    /// Logs only "connected" or "not connected", never an address.
    private let remoteSession = RemoteSessionDetector(
        log: Logger(subsystem: AppIdentity.bundleID, category: "remote")
    )
    private lazy var autoDim = AutoDimController(
        display: display, input: input, settings: model, timer: RunLoopAutoDimTimer(), remote: remoteSession
    )
    /// Re-reads Input Monitoring once a second: while Dark, so a revoke lights the display at
    /// once; while the first-run window is open, so it closes on the grant even though the user
    /// never comes back to the app; and while the monitor is awaited.
    private var permissionPoll: Timer?
    /// Input Monitoring was granted but the monitor couldn't open, and it hasn't opened since.
    /// Turning the permission off and on again, as the first-run window suggests, keeps it set,
    /// so the re-grant is noticed without the user coming back to the app. A permission left off
    /// for `revokedGrace` clears it; the app then reads the permission again when it becomes
    /// active or the menu opens, as for any grant.
    private var awaitsMonitor = false
    /// When Input Monitoring went off while the monitor was awaited, on the uptime clock.
    private var awaitsMonitorRevokedAt: TimeInterval?
    private static let revokedGrace: TimeInterval = 60
    private let firstRun = FirstRunPermission()
    /// The first-run Input Monitoring window, while it is open.
    private var permissionWindow: PermissionWindowController?
    /// Logs only the device class and time of each input event, never anything typed.
    private let inputLog = Logger(subsystem: AppIdentity.bundleID, category: "input")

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
            generalPane: GeneralPane(
                model: model, autoDim: autoDim,
                openPermissions: { [selection] in selection.paneID = "permissions" }
            ),
            inputMonitoring: inputMonitoringPermission,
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
        // First, before anything else: a state saved by a run that crashed or was killed while
        // Dark is restored now. macOS reset the gamma when that process died, but not the
        // brightness or auto-brightness. Skipped when another copy is running: the state is its.
        display.lightNow()
        // Takes over the display's and the input's change callbacks, then reads the permission.
        autoDim.onChange = { [weak self] in self?.displayStateChanged() }
        autoDim.onInput = { [inputLog] event in
            inputLog.debug("Local input: \(String(describing: event.deviceClass), privacy: .public) at \(event.timestamp.timeIntervalSince1970, privacy: .public)")
        }
        input.refreshPermission()
        remoteSession.start()

        LocalizationManager.shared.appStringsBundle = AppResources.stringsBundle

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // Per-bundle-id autosave name so Debug and Release builds keep separate menu bar slots.
        item.autosaveName = "StatusItem-\(AppIdentity.bundleID)"
        item.menu = buildMenu()
        item.isVisible = model.showInMenuBar
        statusItem = item
        updateIcon()

        CGDisplayRegisterReconfigurationCallback(displayReconfigured, Unmanaged.passUnretained(self).toOpaque())

        NotificationCenter.default.addObserver(
            self, selector: #selector(showInMenuBarChanged(_:)),
            name: .displayControlShowInMenuBarChanged, object: nil
        )
        // The user grants Input Monitoring in System Settings, then comes back.
        NotificationCenter.default.addObserver(
            self, selector: #selector(appBecameActive),
            name: NSApplication.didBecomeActiveNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(languageChanged),
            name: .dragonLanguageChanged, object: nil
        )

        if LaunchPolicy.opensSettingsAtLaunch(showInMenuBar: model.showInMenuBar) {
            settingsController.show()
        }
        if firstRun.opensAtLaunch(watching: input.isWatching) {
            showPermissionWindow()
        }

        // A Debug build never starts Sparkle, so it never reads the production appcast.
        if !DragonAbout.isDebugBuild() {
            updater.start()
        }
    }

    /// Quit restores the display. Uninstall ends here too: DragonKit's uninstaller terminates
    /// the app once the bundle is in the Trash. The shared lock files go then, after the restore
    /// let this copy's lock go, and only the ones no other copy holds: DragonKit's cleanup paths
    /// would delete them all. So does this build's dark-state folder, here rather than in
    /// DragonKit's cleanup paths for the same reason as the locks and one more: those are removed
    /// before the app quits, so before the restore here that still needs the saved state.
    func applicationWillTerminate(_ notification: Notification) {
        autoDim.quit()
        let bundleExists = CrashRecovery.canOpenBundle(at: Bundle.main.bundleURL.resolvingSymlinksInPath())
        let currentPID = ProcessInfo.processInfo.processIdentifier
        let copies = { (id: String) in
            NSRunningApplication.runningApplications(withBundleIdentifier: id).map(\.processIdentifier)
        }
        if !bundleExists {
            CrashRecovery.uninstall()
        } else if copies(AppIdentity.bundleID).allSatisfy({ $0 == currentPID }) {
            CrashRecovery.appQuit()
        }
        if UninstallPolicy.removesDisplayLocks(
            bundleExists: bundleExists,
            runningCopies: copies(AppIdentity.releaseBundleID) + copies("\(AppIdentity.releaseBundleID).debug"),
            currentPID: currentPID
        ) {
            FileDisplayLock.shared().removeUnheldFiles()
        }
        if UninstallPolicy.removesDarkState(
            bundleExists: bundleExists, runningCopiesOfThisBuild: copies(AppIdentity.bundleID), currentPID: currentPID
        ) {
            FileDarkStateStore.appDefault().removeFolderIfNothingSaved()
        }
    }

    /// Opening the app again (Finder, Spotlight) while it runs shows Settings, so a hidden menu
    /// bar icon never leaves the user without a way in.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return true
    }

    private func buildMenu() -> NSMenu {
        let menu = StatusMenu.build(
            appItems: StatusMenu.appItems(
                menuState,
                onAllowInputMonitoring: { [weak self] in self?.allowInputMonitoring() },
                onAutoDim: { [weak self] in self?.autoDim.autoDim = $0 },
                onDarkNow: { [weak self] in self?.autoDim.darkNow() },
                onLightNow: { [weak self] in self?.autoDim.lightNow() },
                onDimAfter: { [weak self] in self?.autoDim.dimAfterMinutes = $0 }
            ),
            dragon: StatusMenu.dragonConfig(
                appName: AppIdentity.displayName,
                isDebugBuild: DragonAbout.isDebugBuild(),
                onAbout: { [weak self] in self?.openAbout() },
                onSettings: { [weak self] in self?.openSettings() },
                onCheckForUpdates: { [weak self] in self?.checkForUpdates() }
            )
        )
        menu.delegate = self
        return menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        input.refreshPermission()
        autoDim.refreshHeldElsewhere()
    }

    private var menuState: StatusMenu.State {
        StatusMenu.State(appName: AppIdentity.displayName, status: autoDim.status)
    }

    private func displayStateChanged() {
        if let menu = statusItem?.menu { StatusMenu.apply(menuState, to: menu) }
        updateIcon()
        updatePermissionPoll()
        // Granted and watching: the window closes by itself, and auto-dim is already running.
        // Granted with a monitor that failed to open keeps it open, saying so, while it retries.
        if !autoDim.status.needsInputMonitoring && autoDim.status.isWatching { permissionWindow?.close() }
        permissionWindow?.refreshTitle()
    }

    private func showPermissionWindow() {
        let window = PermissionWindowController(rootView: PermissionWindowView(
            appName: AppIdentity.displayName,
            autoDim: autoDim,
            onDismiss: { [weak self] in self?.permissionWindow?.close() },
            onOpenSettings: { [weak self] in self?.allowInputMonitoring() },
            onTryAgain: { [weak self] in self?.input.refreshPermission() }
        ))
        // Not Now, OK, the close button and the grant all settle it, so it never opens again.
        window.onClose = { [weak self] in
            guard let self else { return }
            firstRun.settle()
            permissionWindow = nil
            updatePermissionPoll()
        }
        permissionWindow = window
        updatePermissionPoll()
        window.show()
    }

    private func updatePermissionPoll() {
        let uptime = ProcessInfo.processInfo.systemUptime
        if input.isWatching {
            awaitsMonitor = false
        } else if input.hasInputMonitoring {
            awaitsMonitor = true
            awaitsMonitorRevokedAt = nil
        } else if awaitsMonitor {
            let revokedAt = awaitsMonitorRevokedAt ?? uptime
            awaitsMonitorRevokedAt = revokedAt
            if uptime - revokedAt >= Self.revokedGrace { awaitsMonitor = false }
        }
        if !awaitsMonitor { awaitsMonitorRevokedAt = nil }
        let polls = display.isDark || permissionWindow != nil || awaitsMonitor
        if polls, permissionPoll == nil {
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.input.refreshPermission()
                    self?.updatePermissionPoll()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            permissionPoll = timer
        } else if !polls {
            permissionPoll?.invalidate()
            permissionPoll = nil
        }
    }

    @objc private func appBecameActive() {
        input.refreshPermission()
        CrashRecovery.setEnabled(model.launchAtLogin)
    }

    /// Asks for Input Monitoring and opens System Settings › Privacy & Security › Input
    /// Monitoring.
    private func allowInputMonitoring() {
        inputMonitoringPermission.performRequest()
        input.refreshPermission()
    }

    private func updateIcon() {
        let status = autoDim.status
        let image = StatusIcon.image(
            dark: status.isDark, autoDim: status.autoDim, blocked: status.isBlocked
        )
        image.accessibilityDescription = AppIdentity.displayName
        statusItem?.button?.image = image
    }

    /// macOS sends several callbacks per change; act once, after things settle, so a display
    /// that just came back can take brightness and gamma again.
    fileprivate func displaysReconfigured() {
        display.noteDisplayChange()
        pendingDisplayChange?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.display.displaysChanged() }
        pendingDisplayChange = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    @objc private func languageChanged() {
        statusItem?.menu = buildMenu()
        permissionWindow?.refreshTitle()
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

private func displayReconfigured(
    _ id: CGDirectDisplayID, _ flags: CGDisplayChangeSummaryFlags, _ userInfo: UnsafeMutableRawPointer?
) {
    guard !flags.contains(.beginConfigurationFlag), let userInfo else { return }
    let delegate = Unmanaged<AppDelegate>.fromOpaque(userInfo).takeUnretainedValue()
    MainActor.assumeIsolated { delegate.displaysReconfigured() }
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
