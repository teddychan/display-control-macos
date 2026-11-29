/// Launch-time decisions that don't need AppKit, so they can be unit tested.
enum LaunchPolicy {
    /// With the menu bar icon hidden there is no other way into the app, so Settings opens at
    /// launch to let the user turn the icon back on.
    static func opensSettingsAtLaunch(showInMenuBar: Bool) -> Bool {
        !showInMenuBar
    }
}
