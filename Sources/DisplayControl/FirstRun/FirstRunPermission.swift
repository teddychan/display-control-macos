import Foundation
import DragonKit

/// Whether the first-run Input Monitoring window opens. It opens at launch only until it is
/// settled: by Not Now, by closing it, or by Input Monitoring being granted. After that the
/// menu's Allow Input Monitoring… item and the Permissions pane are the way back.
@MainActor
final class FirstRunPermission {
    private static let settledKey = "firstRunPermissionSettled"
    private let defaults: UserDefaults

    /// The app's own defaults domain, not the settings suite: restoring an older backup replaces
    /// the whole suite and would bring the window back. Uninstall clears this domain too.
    /// The parameter exists for tests.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// A launch that finds the permission already granted settles it for good, so a later
    /// revoke never brings the window back.
    func opensAtLaunch(granted: Bool) -> Bool {
        if granted { settle() }
        return !defaults.bool(forKey: Self.settledKey)
    }

    func settle() {
        defaults.set(true, forKey: Self.settledKey)
    }
}

/// The window's text, from the approved design. The note is a promise the input monitor keeps
/// (see `LocalInputMonitor.swift`); it changes only together with that code.
struct PermissionWindowText {
    let title: String
    let body: String
    let picture: String
    let note: String
    let notNow: String
    let openSettings: String

    /// `displayName` is the chosen display's, or nil when none is connected.
    @MainActor
    init(appName: String, displayName: String?, localize: (String) -> String = { L($0) }) {
        title = localize("app.firstRun.title")
        if let displayName {
            body = String(format: localize("app.firstRun.body"), appName, displayName)
        } else {
            body = String(format: localize("app.firstRun.bodyAnyDisplay"), appName)
        }
        picture = String(format: localize("app.firstRun.picture"), appName)
        note = localize("app.firstRun.note")
        notNow = localize("app.firstRun.notNow")
        openSettings = localize("app.firstRun.openSettings")
    }
}
