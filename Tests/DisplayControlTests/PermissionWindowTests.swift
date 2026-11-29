import Foundation
import Testing
@testable import DisplayControl

@MainActor
struct PermissionWindowTests {
    // MARK: Show or don't show

    @Test func firstLaunchWithoutPermissionOpensTheWindow() {
        let suite = TestSuite()
        defer { suite.remove() }

        #expect(FirstRunPermission(defaults: UserDefaults(suiteName: suite.name)!).opensAtLaunch(granted: false))
    }

    @Test func firstLaunchWithPermissionNeverOpensItEvenAfterARevoke() {
        let suite = TestSuite()
        defer { suite.remove() }

        #expect(!FirstRunPermission(defaults: UserDefaults(suiteName: suite.name)!).opensAtLaunch(granted: true))
        #expect(!FirstRunPermission(defaults: UserDefaults(suiteName: suite.name)!).opensAtLaunch(granted: false))
    }

    @Test func notNowKeepsItClosedOnLaterLaunches() {
        let suite = TestSuite()
        defer { suite.remove() }

        let first = FirstRunPermission(defaults: UserDefaults(suiteName: suite.name)!)
        #expect(first.opensAtLaunch(granted: false))
        first.settle()

        #expect(!FirstRunPermission(defaults: UserDefaults(suiteName: suite.name)!).opensAtLaunch(granted: false))
    }

    @Test func quittingWithTheWindowOpenShowsItAgainNextLaunch() {
        let suite = TestSuite()
        defer { suite.remove() }

        #expect(FirstRunPermission(defaults: UserDefaults(suiteName: suite.name)!).opensAtLaunch(granted: false))
        #expect(FirstRunPermission(defaults: UserDefaults(suiteName: suite.name)!).opensAtLaunch(granted: false))
    }

    // MARK: Text

    /// One language's app strings, whatever language the app is set to.
    private func localized(_ language: String) -> (String) -> String {
        let path = AppResources.stringsBundle.path(
            forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: language
        )
        let bundle = path.flatMap { Bundle(path: ($0 as NSString).deletingLastPathComponent) }
        return { bundle?.localizedString(forKey: $0, value: $0, table: nil) ?? $0 }
    }

    @Test func englishTextIsTheApprovedDesign() {
        let text = PermissionWindowText(appName: "Display Control", displayName: "Studio Display", localize: localized("en"))

        #expect(text.title == "Allow Input Monitoring")
        #expect(text.body == "Display Control turns your Studio Display dark when nobody is at the Mac. To light it the moment you're back, it needs to notice your key presses and trackpad touches.")
        #expect(text.note == "It only checks that input happened. It never reads or keeps what you type. Until you allow it, auto-dim stays off.")
        #expect(text.notNow == "Not Now")
        #expect(text.openSettings == "Open System Settings")
    }

    @Test func bodyNamesTheChosenDisplay() {
        let text = PermissionWindowText(appName: "Display Control", displayName: "LG UltraFine", localize: localized("en"))

        #expect(text.body.hasPrefix("Display Control turns your LG UltraFine dark when nobody is at the Mac."))
    }

    @Test func bodyWithoutADisplaySaysYourDisplay() {
        let text = PermissionWindowText(appName: "Display Control", displayName: nil, localize: localized("en"))

        #expect(text.body.hasPrefix("Display Control turns your display dark when nobody is at the Mac."))
    }

    @Test func everyLanguageNamesTheAppAndTheDisplay() {
        for language in ["en", "es", "fr", "ja", "ko", "ru", "zh-Hans", "zh-Hant"] {
            let text = PermissionWindowText(appName: "Display Control", displayName: "Studio Display", localize: localized(language))
            for string in [text.title, text.body, text.note, text.notNow, text.openSettings, text.picture] {
                #expect(!string.hasPrefix("app."), "\(language): \(string)")
            }
            #expect(text.body.contains("Display Control"), "\(language)")
            #expect(text.body.contains("Studio Display"), "\(language)")
            #expect(text.picture.contains("Display Control"), "\(language)")
            let generic = PermissionWindowText(appName: "Display Control", displayName: nil, localize: localized(language))
            #expect(generic.body.contains("Display Control") && !generic.body.contains("%"), "\(language)")
        }
    }
}
