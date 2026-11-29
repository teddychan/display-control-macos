import Foundation
import Testing
@testable import DisplayControl

@MainActor
struct SettingsModelTests {
    @Test func freshInstallRegistersLaunchAtLogin() {
        var calls: [Bool] = []
        let suite = TestSuite()
        defer { suite.remove() }

        let model = SettingsModel(suiteName: suite.name, setLoginItem: { calls.append($0) })

        #expect(model.launchAtLogin)
        #expect(calls == [true])
    }

    @Test func turningLaunchAtLoginOffUnregistersAndPersists() {
        var calls: [Bool] = []
        let suite = TestSuite()
        defer { suite.remove() }

        let model = SettingsModel(suiteName: suite.name, setLoginItem: { calls.append($0) })
        model.launchAtLogin = false
        let relaunched = SettingsModel(suiteName: suite.name, setLoginItem: { calls.append($0) })

        #expect(!relaunched.launchAtLogin)
        #expect(calls == [true, false, false])
    }

    @Test func hiddenIconPersistsSoNextLaunchOpensSettings() {
        let suite = TestSuite()
        defer { suite.remove() }

        let model = SettingsModel(suiteName: suite.name, setLoginItem: { _ in })
        model.showInMenuBar = false
        let relaunched = SettingsModel(suiteName: suite.name, setLoginItem: { _ in })

        #expect(LaunchPolicy.opensSettingsAtLaunch(showInMenuBar: relaunched.showInMenuBar))
    }
}
