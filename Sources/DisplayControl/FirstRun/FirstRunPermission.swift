import Foundation
import DragonKit

/// Whether the first-run Input Monitoring window opens. It opens at launch only until it is
/// settled: by Not Now or OK, by closing it, or by the input monitor opening. After that the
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

    /// A launch that finds the input monitor open (the permission granted and working) settles
    /// it for good, so a later revoke never brings the window back. Granted with a monitor that
    /// can't open doesn't: the window shows that state.
    func opensAtLaunch(watching: Bool) -> Bool {
        if watching { settle() }
        return !defaults.bool(forKey: Self.settledKey)
    }

    func settle() {
        defaults.set(true, forKey: Self.settledKey)
    }
}

/// The window's text, from the approved design. The note is a promise the input monitor keeps
/// (see `LocalInputMonitor.swift`); it changes only together with that code.
struct PermissionWindowText {
    /// Input Monitoring is granted but the monitor couldn't open: the window says auto-dim is
    /// paused while the app retries, rather than sending the user to a switch that is already on.
    let monitorUnavailable: Bool
    let title: String
    let body: String
    let picture: String
    let note: String
    /// Not Now, or Try Again when the monitor can't open.
    let secondary: String
    /// Open System Settings, or OK when the monitor can't open.
    let primary: String

    @MainActor
    init(appName: String, status: AutoDimStatus, localize: (String) -> String = { L($0) }) {
        monitorUnavailable = !status.needsInputMonitoring && !status.isWatching
        picture = String(format: localize("app.firstRun.picture"), appName)
        if monitorUnavailable {
            title = localize("app.firstRun.unavailable.title")
            body = String(format: localize("app.firstRun.unavailable.body"), appName)
            note = String(format: localize("app.firstRun.unavailable.note"), appName)
            secondary = localize("app.firstRun.tryAgain")
            primary = localize("app.firstRun.ok")
            return
        }
        title = localize("app.firstRun.title")
        if let displayName = status.displayName {
            body = String(format: localize("app.firstRun.body"), appName, displayName)
        } else {
            body = String(format: localize("app.firstRun.bodyAnyDisplay"), appName)
        }
        note = localize("app.firstRun.note")
        secondary = localize("app.firstRun.notNow")
        primary = localize("app.firstRun.openSettings")
    }
}
