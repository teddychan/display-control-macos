import Foundation
import Testing
import DragonKit
import DragonKitUpdates
@testable import DisplayControl

@MainActor
struct SettingsPanesTests {
    @Test func paneOrderMatchesCanon() {
        let suite = TestSuite()
        defer { suite.remove() }
        let model = SettingsModel(suiteName: suite.name, setLoginItem: { _ in })
        let access = FakeInputMonitoringAccess(granted: true)
        let display = DisplayController(hardware: FakeDisplayHardware([]), store: MemoryDarkStateStore(), lock: FakeDisplayLock())
        let autoDim = AutoDimController(
            display: display,
            input: LocalInputController(display: display, monitor: FakeInputMonitor(), access: access),
            settings: model,
            timer: FakeAutoDimTimer(clock: FakeClock())
        )
        let panes = SettingsPanes.make(
            generalPane: GeneralPane(model: model, autoDim: autoDim, openPermissions: {}),
            inputMonitoring: InputMonitoringPermission.make(access: access),
            backupConfig: BackupConfig(appName: "Display Control", suiteName: "test.suite", appVersion: "0.1.0", relaunch: {}),
            updater: DragonUpdater(),
            aboutContent: AboutContent(
                appName: "Display Control",
                versionString: "v0.1.0",
                copyright: DragonAbout.copyright(years: "2026", holder: "Teddy Chan"),
                websiteURL: URL(string: "https://www.dragonapp.com/display-control-macos/")!,
                supportURL: URL(string: "https://github.com/teddychan/display-control-macos/issues")!,
                licensesURL: URL(string: "https://www.dragonapp.com/display-control-macos/licenses/")!,
                license: "MIT"
            ),
            uninstallConfig: UninstallConfig(appName: "Display Control", bundleID: "test.bundle", checklistItems: []),
            onUninstallCancel: {}
        )
        #expect(panes.map(\.id) == [
            "general", "permissions", "backup", "whatsnew", "updates", "about", "uninstall",
        ])
    }

    @Test func generalPaneSaysWhyAutoDimIsPausedAsTheMenuDoes() {
        LocalizationManager.shared.appStringsBundle = AppResources.stringsBundle
        var status = AutoDimStatus(
            isDark: false, displayName: "Studio Display", autoDim: true, dimAfterMinutes: 5,
            needsInputMonitoring: false, canGoDark: false
        )
        status.savedStateUnreadable = true
        #expect(StatusMenu.pausedDetail(status, appName: "Display Control")
            == "Display Control can't read the settings it saved to restore this display. It keeps trying.")
        status.needsInputMonitoring = true
        #expect(StatusMenu.pausedDetail(status, appName: "Display Control")
            == "Display Control needs Input Monitoring to notice when you're back at the desk.")
        status = AutoDimStatus(
            isDark: false, displayName: "Studio Display", autoDim: true, dimAfterMinutes: 5,
            needsInputMonitoring: false, canGoDark: false, isWatching: false
        )
        #expect(StatusMenu.pausedDetail(status, appName: "Display Control")
            == "Can't watch the keyboard and trackpad right now")
    }
}
