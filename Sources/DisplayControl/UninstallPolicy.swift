/// Uninstall decisions that don't need AppKit, so they can be unit tested.
enum UninstallPolicy {
    /// Whether quitting removes the shared display lock files. Only after an uninstall: DragonKit
    /// moves the bundle to the Trash and then terminates the app, so a missing bundle means
    /// uninstalled. And only while no other copy, Release or Debug, is running: an older build
    /// could lock a file just as it is removed, without checking that it is still there, and a
    /// copy going Dark during the cleanup could find its lock briefly taken. `runningCopies` is
    /// every running copy of either build and may include this process.
    static func removesDisplayLocks(bundleExists: Bool, runningCopies: [Int32], currentPID: Int32) -> Bool {
        !bundleExists && !runningCopies.contains { $0 != currentPID }
    }
}
