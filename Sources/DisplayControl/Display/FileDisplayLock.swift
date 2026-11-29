import Foundation

/// A `flock` on one file per display, in a folder every copy of the app shares.
///
/// The kernel drops a `flock` when its process dies, so a copy that crashed or was killed never
/// blocks another one. The lock files stay behind, empty: deleting one while another copy has it
/// open would let a third copy lock a new file of the same name at the same time.
final class FileDisplayLock: DisplayLock {
    private let folder: URL
    private var held: [DisplayKey: Int32] = [:]

    init(folder: URL) {
        self.folder = folder
    }

    deinit {
        held.values.forEach { close($0) }
    }

    /// In the user's temporary folder, under the release bundle id rather than the running one:
    /// the Release and Debug builds must find the same files.
    static func shared() -> FileDisplayLock {
        FileDisplayLock(folder: URL.temporaryDirectory
            .appending(path: "\(AppIdentity.releaseBundleID).locks", directoryHint: .isDirectory))
    }

    func path(for display: DisplayKey) -> String {
        folder.appending(path: "\(display.vendor)-\(display.model)-\(display.serial).lock").path
    }

    func acquire(_ display: DisplayKey) -> Bool {
        if held[display] != nil { return true }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fd = open(path(for: display), O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return false }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            return false
        }
        held[display] = fd
        return true
    }

    func release(_ display: DisplayKey) {
        // Closing the file drops the lock.
        guard let fd = held.removeValue(forKey: display) else { return }
        close(fd)
    }
}
