/// Launch-time decisions that don't need AppKit, so they can be unit tested.
enum LaunchPolicy {
    /// With the menu bar icon hidden there is no other way into the app, so Settings opens at
    /// launch to let the user turn the icon back on.
    static func opensSettingsAtLaunch(showInMenuBar: Bool) -> Bool {
        !showInMenuBar
    }

    /// Whether this copy takes over the saved pre-dark state. Another running copy with the same
    /// bundle id (the Backup relaunch handoff, say) owns it and restores it itself; adopting it
    /// here would restore a display that copy still holds Dark, and this copy's Quit would later
    /// reapply stale values. `runningCopies` may include this process.
    static func adoptsSavedDisplayState(runningCopies: [Int32], currentPID: Int32) -> Bool {
        !runningCopies.contains { $0 != currentPID }
    }
}
