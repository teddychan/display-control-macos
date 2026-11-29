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

    @Test func aLoneCopyAdoptsTheSavedDisplayState() {
        #expect(LaunchPolicy.adoptsSavedDisplayState(runningCopies: [42], currentPID: 42))
        #expect(LaunchPolicy.adoptsSavedDisplayState(runningCopies: [], currentPID: 42))
    }

    @Test func anotherRunningCopyKeepsItsSavedDisplayState() {
        #expect(!LaunchPolicy.adoptsSavedDisplayState(runningCopies: [42, 7], currentPID: 42))
    }
}
