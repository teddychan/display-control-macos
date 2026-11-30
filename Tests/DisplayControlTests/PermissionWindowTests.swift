import Foundation
import Testing
@testable import DisplayControl

@MainActor
struct PermissionWindowTests {
    // MARK: Show or don't show

    @Test func firstLaunchWithoutPermissionOpensTheWindow() {
        let suite = TestSuite()
        defer { suite.remove() }

        #expect(FirstRunPermission(defaults: UserDefaults(suiteName: suite.name)!).opensAtLaunch(watching: false))
    }

    @Test func firstLaunchWithPermissionNeverOpensItEvenAfterARevoke() {
        let suite = TestSuite()
        defer { suite.remove() }

        #expect(!FirstRunPermission(defaults: UserDefaults(suiteName: suite.name)!).opensAtLaunch(watching: true))
        #expect(!FirstRunPermission(defaults: UserDefaults(suiteName: suite.name)!).opensAtLaunch(watching: false))
    }

    @Test func notNowKeepsItClosedOnLaterLaunches() {
        let suite = TestSuite()
        defer { suite.remove() }

        let first = FirstRunPermission(defaults: UserDefaults(suiteName: suite.name)!)
        #expect(first.opensAtLaunch(watching: false))
        first.settle()

        #expect(!FirstRunPermission(defaults: UserDefaults(suiteName: suite.name)!).opensAtLaunch(watching: false))
    }

    @Test func quittingWithTheWindowOpenShowsItAgainNextLaunch() {
        let suite = TestSuite()
        defer { suite.remove() }

        #expect(FirstRunPermission(defaults: UserDefaults(suiteName: suite.name)!).opensAtLaunch(watching: false))
        #expect(FirstRunPermission(defaults: UserDefaults(suiteName: suite.name)!).opensAtLaunch(watching: false))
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

    /// The status the window reads; by default Input Monitoring is missing.
    private func status(
        displayName: String? = "Studio Display", needsInputMonitoring: Bool = true, isWatching: Bool = false
    ) -> AutoDimStatus {
        AutoDimStatus(
            isDark: false, displayName: displayName, autoDim: true, dimAfterMinutes: 5,
            needsInputMonitoring: needsInputMonitoring, canGoDark: true, isWatching: isWatching
        )
    }

    private func windowText(_ status: AutoDimStatus, _ language: String = "en") -> PermissionWindowText {
        PermissionWindowText(appName: "Display Control", status: status, localize: localized(language))
    }

    @Test func englishTextIsTheApprovedDesign() {
        let text = windowText(status())

        #expect(text.title == "Allow Input Monitoring")
        #expect(text.body == "Display Control turns your Studio Display dark when nobody is at the Mac. To light it the moment you're back, it needs to notice your key presses and trackpad touches.")
        #expect(text.note == "It only checks that input happened. It never reads or keeps what you type. Until you allow it, Dark When Away stays paused.")
        #expect(text.secondary == "Not Now")
        #expect(text.primary == "Open System Settings")
        #expect(!text.monitorUnavailable)
    }

    @Test func grantedButNotWatchingShowsTheApprovedDesign() {
        let text = windowText(status(needsInputMonitoring: false, isWatching: false))

        #expect(text.monitorUnavailable)
        #expect(text.title == "Can't Watch the Keyboard and Trackpad")
        #expect(text.body == "Input Monitoring is allowed, but Display Control can't reach your keyboard and trackpad right now. It keeps trying on its own. Until it can, Dark When Away stays paused, so the display never goes dark with no way to light it.")
        #expect(text.note == "If this doesn't clear up, turn Display Control off and on again in Input Monitoring. It only checks that input happened. It never reads or keeps what you type.")
        #expect(text.primary == "OK")
        #expect(text.secondary == "Try Again")
        #expect(text.picture == "System Settings › Privacy & Security › Input Monitoring, with Display Control switched on")
    }

    @Test func aRevokeWhileTheMonitorCantOpenAsksForThePermissionAgain() {
        let text = windowText(status(needsInputMonitoring: true, isWatching: false))

        #expect(!text.monitorUnavailable)
        #expect(text.title == "Allow Input Monitoring")
        #expect(text.primary == "Open System Settings")
    }

    @Test func bodyNamesTheChosenDisplay() {
        let text = windowText(status(displayName: "LG UltraFine"))

        #expect(text.body.hasPrefix("Display Control turns your LG UltraFine dark when nobody is at the Mac."))
    }

    @Test func bodyWithoutADisplaySaysYourDisplay() {
        let text = windowText(status(displayName: nil))

        #expect(text.body.hasPrefix("Display Control turns your display dark when nobody is at the Mac."))
    }

    @Test func everyLanguageNamesTheAppAndTheDisplay() {
        for language in ["en", "es", "fr", "ja", "ko", "ru", "zh-Hans", "zh-Hant"] {
            let text = windowText(status(), language)
            for string in [text.title, text.body, text.note, text.secondary, text.primary, text.picture] {
                #expect(!string.hasPrefix("app."), "\(language): \(string)")
            }
            #expect(text.body.contains("Display Control"), "\(language)")
            #expect(text.body.contains("Studio Display"), "\(language)")
            #expect(text.picture.contains("Display Control"), "\(language)")
            let generic = windowText(status(displayName: nil), language)
            #expect(generic.body.contains("Display Control") && !generic.body.contains("%"), "\(language)")
        }
    }

    @Test func everyLanguageHasTheGrantedButNotWatchingText() {
        let english = windowText(status(needsInputMonitoring: false, isWatching: false))
        for language in ["en", "es", "fr", "ja", "ko", "ru", "zh-Hans", "zh-Hant"] {
            let text = windowText(status(needsInputMonitoring: false, isWatching: false), language)
            for string in [text.title, text.body, text.note, text.secondary, text.primary] {
                #expect(!string.hasPrefix("app.") && !string.contains("%"), "\(language): \(string)")
            }
            #expect(text.body.contains("Display Control"), "\(language)")
            #expect(text.note.contains("Display Control"), "\(language)")
            #expect(text.title != windowText(status(), language).title, "\(language)")
            if language != "en" { #expect(text.body != english.body, "\(language)") }
        }
    }
}
