/// Uninstall decisions that don't need AppKit, so they can be unit tested.
enum UninstallPolicy {
    /// Whether quitting removes the shared display lock files. Only after an uninstall: DragonKit
    /// moves the bundle to the Trash and then terminates the app, so a missing bundle means
    /// uninstalled. And only while no other copy, Release or Debug, is running: an older build
    /// could lock a file just as it is removed, without checking that it is still there, and a
    /// copy going Dark during the cleanup could find its lock briefly taken. `runningCopies` is
    /// every running copy of either build and may include this process.
    ///
    /// The check is a snapshot: an older build launched during the cleanup could still lock a file
    /// just as it goes. Accepted: no release shipped before the cleanup (#49) and its inode check
    /// came in, and the only full fix is never deleting the files, which is what #44 undoes.
    static func removesDisplayLocks(bundleExists: Bool, runningCopies: [Int32], currentPID: Int32) -> Bool {
        !bundleExists && !runningCopies.contains { $0 != currentPID }
    }

    /// Whether quitting removes this build's own dark-state folder. Only after an uninstall, and
    /// only while no other copy of this build runs: that copy owns the state and may be saving
    /// it. The other build keeps its own folder, so it doesn't count. The folder itself goes only
    /// once nothing is saved (`FileDarkStateStore.removeFolderIfNothingSaved`).
    ///
    /// Accepted limits, since DragonKit offers no hook after a successful uninstall: a bundle moved
    /// away while running reads as uninstalled too, and the process check is a snapshot. Neither
    /// can remove a saved state: the most either costs is stray files in this build's own folder,
    /// or one Dark that fails to save and so leaves the display lit.
    static func removesDarkState(bundleExists: Bool, runningCopiesOfThisBuild: [Int32], currentPID: Int32) -> Bool {
        !bundleExists && !runningCopiesOfThisBuild.contains { $0 != currentPID }
    }
}
