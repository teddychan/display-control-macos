import Foundation

/// A `flock` on one empty file per display, in a folder every copy of the app shares.
///
/// The kernel drops a `flock` when its process dies, so a copy that crashed or was killed never
/// blocks another one. The lock files stay behind, and live in Application Support rather than a
/// temporary folder: a file deleted or purged while another copy has it open would let a third
/// copy lock a new file of the same name at the same time.
final class FileDisplayLock: DisplayLock {
    private let folder: URL
    private var held: [DisplayKey: Int32] = [:]

    init(folder: URL) {
        self.folder = folder
    }

    deinit {
        held.values.forEach { close($0) }
    }

    /// Named after the release bundle id rather than the running one: the Release and Debug
    /// builds must find the same files.
    static func shared() -> FileDisplayLock {
        FileDisplayLock(folder: URL.applicationSupportDirectory
            .appending(path: "\(AppIdentity.releaseBundleID).locks", directoryHint: .isDirectory))
    }

    func path(for display: DisplayKey) -> String {
        folder.appending(path: "\(display.vendor)-\(display.model)-\(display.serial).lock").path
    }

    func acquire(_ display: DisplayKey) -> Bool {
        if held[display] != nil { return true }
        guard let fd = lockedFile(display) else { return false }
        held[display] = fd
        return true
    }

    /// Takes the lock and lets it go at once, so another copy's Dark that lands in between finds
    /// it held and doesn't go Dark: only ever asked for when the menu opens.
    func isHeldElsewhere(_ display: DisplayKey) -> Bool {
        guard held[display] == nil else { return false }
        guard let fd = lockedFile(display) else { return errno == EWOULDBLOCK }
        close(fd)
        return false
    }

    /// An open file descriptor holding the display's lock, or `nil` with `errno` set.
    private func lockedFile(_ display: DisplayKey) -> Int32? {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fd = open(path(for: display), O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return nil }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            let error = errno
            close(fd)
            errno = error
            return nil
        }
        return fd
    }

    func release(_ display: DisplayKey) {
        // Closing the file drops the lock.
        guard let fd = held.removeValue(forKey: display) else { return }
        close(fd)
    }
}
