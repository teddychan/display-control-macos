import Foundation
import Testing
@testable import DisplayControl

@MainActor
struct SettingsModelTests {
    private func freshSuite() -> String {
        let name = "display-control-tests-\(UUID().uuidString)"
        UserDefaults().removePersistentDomain(forName: name)
        return name
    }

    @Test func freshInstallRegistersLaunchAtLogin() {
        var calls: [Bool] = []
        let suite = freshSuite()
        defer { UserDefaults().removePersistentDomain(forName: suite) }

        let model = SettingsModel(suiteName: suite, setLoginItem: { calls.append($0) })

        #expect(model.launchAtLogin)
        #expect(calls == [true])
    }

    @Test func turningLaunchAtLoginOffUnregistersAndPersists() {
        var calls: [Bool] = []
        let suite = freshSuite()
        defer { UserDefaults().removePersistentDomain(forName: suite) }

        let model = SettingsModel(suiteName: suite, setLoginItem: { calls.append($0) })
        model.launchAtLogin = false
        let relaunched = SettingsModel(suiteName: suite, setLoginItem: { calls.append($0) })

        #expect(!relaunched.launchAtLogin)
        #expect(calls == [true, false, false])
    }

    @Test func hiddenIconPersistsSoNextLaunchOpensSettings() {
        let suite = freshSuite()
        defer { UserDefaults().removePersistentDomain(forName: suite) }

        let model = SettingsModel(suiteName: suite, setLoginItem: { _ in })
        model.showInMenuBar = false
        let relaunched = SettingsModel(suiteName: suite, setLoginItem: { _ in })

        #expect(LaunchPolicy.opensSettingsAtLaunch(showInMenuBar: relaunched.showInMenuBar))
    }
}
