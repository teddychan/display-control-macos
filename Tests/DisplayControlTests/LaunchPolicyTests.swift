import Testing
@testable import DisplayControl

struct LaunchPolicyTests {
    @Test func hiddenIconOpensSettingsAtLaunch() {
        #expect(LaunchPolicy.opensSettingsAtLaunch(showInMenuBar: false))
    }

    @Test func visibleIconDoesNotOpenSettingsAtLaunch() {
        #expect(!LaunchPolicy.opensSettingsAtLaunch(showInMenuBar: true))
    }

    @Test func freshInstallDefaultsLaunchAtLoginAndIconOn() {
        let defaults = AppSettings()
        #expect(defaults.launchAtLogin)
        #expect(defaults.showInMenuBar)
    }
}
