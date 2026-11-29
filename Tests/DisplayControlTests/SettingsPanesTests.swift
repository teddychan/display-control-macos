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
        let panes = SettingsPanes.make(
            generalPane: GeneralPane(model: model),
            inputMonitoring: InputMonitoringPermission.make(access: FakeInputMonitoringAccess(granted: true)),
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
}
